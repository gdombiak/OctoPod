import Foundation

/// Object that represent the Serial Terminal. It keeps track of the logs that were received
/// Logs are cleaned up when connecting to a new printer
class Terminal {
    
    enum Filter {
        case temperature
        case sd
    }
    
    private let MAX_LOG_SIZE = 200
    private let MAX_COMMANDS_SIZE = 15

    private static let COMMANDS_HISTORY_KEY = "TERMINAL_COMMANDS_HISTORY_KEY"

    /// Protects log arrays, filters, and the retention limit. Callers copy a snapshot
    /// under this lock and must not invoke callbacks, network work, or UI while holding it.
    private let logLock = NSLock()
    private var storedLogs = Array<String>()
    private var storedFilteredLog = Array<String>()
    private var storedFilters = Array<Filter>()

    /// Keeps unfiltered entries
    var logs: Array<String> {
        logLock.withLock { storedLogs }
    }
    /// Log that holds filtered entries. Use only when filters is not empty
    var filteredLog: Array<String> {
        logLock.withLock { storedFilteredLog }
    }
    /// Filter to use for appending entries to filteredLog
    var filters: Array<Filter> {
        get {
            logLock.withLock { storedFilters }
        }
        set {
            logLock.withLock {
                storedFilters = newValue
                storedFilteredLog.removeAll()
                if !storedFilters.isEmpty {
                    appendEntriesFilteredLogLocked(entries: storedLogs)
                }
            }
        }
    }
    
    /// List of GCode commands that was sent from the terminal. List is shared
    /// with all printer
    private(set) var commandsHistory: Array<String> = Array()
    
    init() {
        // Retrieve history of stored commands
        let defaults = UserDefaults.standard
        if let storedCommands = defaults.array(forKey: Terminal.COMMANDS_HISTORY_KEY) as? Array<String> {
            commandsHistory = storedCommands
        }
    }

    /// Consistent copy of the lines the Terminal screen should render.
    func displayedLogs() -> [String] {
        logLock.withLock {
            storedFilters.isEmpty ? storedLogs : storedFilteredLog
        }
    }
    
    /// Notification that we are about to connect to OctoPrint
    func websocketNewConnection() {
        logLock.withLock {
            // Clean up the logs since we are starting from scratch
            storedLogs.removeAll()
            storedFilteredLog.removeAll()
        }
    }

    /// Notification that we connected to OctoPrint via websockets
    func websocketConnected() {
        logLock.withLock {
            // Clean up the logs since we are starting from scratch
            storedLogs.removeAll()
            storedFilteredLog.removeAll()
        }
    }
    
    /// Notification that OctoPrint state has changed. This may include printer status information
    func currentStateUpdated(event: CurrentStateEvent) {
        if let newLogs = event.logs {
            if newLogs.isEmpty {
                // Nothing to do here
                return
            }
            logLock.withLock {
                // Append new entries to log
                appendLogEntries(log: &storedLogs, newEntries: newLogs)

                if !storedFilters.isEmpty {
                    appendEntriesFilteredLogLocked(entries: newLogs)
                }
            }
        }
    }

    // MARK: - Commands history
    
    func addCommand(command: String) {
        // Command can only be in the history once. Remove any previous entries
        commandsHistory.removeAll { (cmd) -> Bool in
            return cmd == command
        }
        // Add new command to the front of the Array
        commandsHistory.insert(command, at: 0)
        // Check that we are not exceeding max size
        if commandsHistory.count > MAX_COMMANDS_SIZE {
            // Remove oldest command
            commandsHistory.removeLast()
        }
        // Store history
        let defaults = UserDefaults.standard
        defaults.set(commandsHistory, forKey: Terminal.COMMANDS_HISTORY_KEY)
    }
    
    /// Remove command specified at given position
    /// - parameter position: zero index position of the command to remove from history
    func removeCommand(position: Int) {
        commandsHistory.remove(at: position)
        // Store history
        let defaults = UserDefaults.standard
        defaults.set(commandsHistory, forKey: Terminal.COMMANDS_HISTORY_KEY)
    }

    // MARK: - Private functions
    
    fileprivate func appendEntriesFilteredLogLocked(entries: Array<String>) {
        // Filter our entries that do not pass filters
        let newEntries = entries.filter { (entry: String) -> Bool in
            for filter in storedFilters {
                switch filter {
                case Filter.temperature:
                    if let _ = entry.range(of: #"(Send: (N\d+\s+)?M105)|(Recv:\s+(ok\s+((P|B|N)\d+\s+)*)?(B|T\d*):\d+)"#, options: .regularExpression, range: nil, locale: nil) {
                        return false
                    }
                case Filter.sd:
                    if let _ = entry.range(of: #"(Send: (N\d+\s+)?M27)|(Recv: SD printing byte)|(Recv: Not SD printing)"#, options: .regularExpression, range: nil, locale: nil) {
                        return false
                    }
                }
            }
            return true
        }
        // Append filtered entries to filtered log
        appendLogEntries(log: &storedFilteredLog, newEntries: newEntries)
    }
    
    fileprivate func appendLogEntries(log: inout Array<String>, newEntries: Array<String>) {
        // Make sure that we do not go over the limit of logs we keep in memory
        if log.count + newEntries.count > MAX_LOG_SIZE {
            let toDeleteCount = log.count + newEntries.count - MAX_LOG_SIZE
            if toDeleteCount >= log.count {
                log.removeAll()
            } else {
                log.removeFirst(toDeleteCount)
            }
        }
        
        // Add new logs
        log.append(contentsOf: newEntries)
    }
}
