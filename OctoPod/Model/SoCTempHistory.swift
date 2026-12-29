import Foundation

class SoCTempHistory {
    
    private let MAX_HISTORY_SIZE = 400

    struct Temp {
        // Time when temp was measured
        var tempTime: Int?

        // SoC temperature
        var tempActual: Double?
        
        mutating func parseTemps(data: NSDictionary) {
            if let temp = data["temp"] as? Double {
                tempActual = temp
            }
            
            if let time = data["time"] as? Int {
                tempTime = time
            }
        }
    }
    
    /// Snapshot of the stored history. HTTP and WebSocket callbacks append on background queues while the chart reads on main.
    var temps: Array<Temp> {
        queue.sync { storedTemps }
    }
    private let queue = DispatchQueue(label: "socTempUpdateQueue")
    private var storedTemps: Array<Temp> = Array()
    
    func addHistory(history: Array<Temp>) {
        queue.sync {
            storedTemps = Array()
            storedTemps.append(contentsOf: history)

            // Make sure that we do not go over the limit of history we keep in memory
            if history.count > MAX_HISTORY_SIZE {
                let toDeleteCount = history.count - MAX_HISTORY_SIZE
                storedTemps.removeFirst(toDeleteCount)
            }
        }
    }
    
    func addTemp(temp: Temp) {
        queue.sync {
            // Make sure that we do not go over the limit of history we keep in memory
            if storedTemps.count > MAX_HISTORY_SIZE {
                storedTemps.removeFirst(1)
            }
            storedTemps.append(temp)
        }
    }
    
    func clear() {
        queue.sync {
            storedTemps = Array()
        }
    }
}
