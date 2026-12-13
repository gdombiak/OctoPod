import UIKit
import AVKit

class TimelapseViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, DefaultPrinterManagerDelegate {

    private var currentTheme: Theme.ThemeChoice!
    private var tabBarConstraint: NSLayoutConstraint?
    private let emptyLabel = UILabel()

    let printerManager: PrinterManager = { return (UIApplication.shared.delegate as! AppDelegate).printerManager! }()
    let octoprintClient: OctoPrintClient = { return (UIApplication.shared.delegate as! AppDelegate).octoprintClient }()
    let appConfiguration: AppConfiguration = { return (UIApplication.shared.delegate as! AppDelegate).appConfiguration }()
    let defaultPrinterManager: DefaultPrinterManager = { return (UIApplication.shared.delegate as! AppDelegate).defaultPrinterManager }()

    @IBOutlet weak var tableView: UITableView!
    var refreshControl: UIRefreshControl?

    var progressView: UIProgressView!
    var progressLabel: UILabel!

    var files: Array<Timelapse> = Array()

    var itemDelegate: AVAssetResourceLoaderDelegate?

    override func viewDidLoad() {
        super.viewDidLoad()

        // Remember current theme so we know when to repaint
        currentTheme = Theme.currentTheme()

        // Create, configure and add UIRefreshControl to table view
        refreshControl = UIRefreshControl()
        tableView.addSubview(refreshControl!)
        tableView.alwaysBounceVertical = true
        self.refreshControl?.addTarget(self, action: #selector(refreshFiles), for: UIControl.Event.valueChanged)

        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "timelapse_cell")
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 82
        tableView.separatorStyle = .none
        tableView.contentInset.top = 8
        tableView.contentInset.bottom = 8
        configureEmptyState()
        
        // Add Progress View
        progressView = UIProgressView(progressViewStyle: .bar)
        self.progressView.setProgress(0.5, animated: false)
        self.progressView.backgroundColor = UIColor.lightGray
        progressView.isHidden = true
        progressView.frame = CGRect(x: 40, y: view.frame.size.height / 2, width: view.frame.size.width - 80, height: 40)
        tableView.addSubview(progressView)
        NSLayoutConstraint.activate([
            progressView.centerXAnchor.constraint(equalTo: self.tableView.centerXAnchor),
            progressView.centerYAnchor.constraint(equalTo: self.tableView.centerYAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 45),
            progressView.widthAnchor.constraint(equalToConstant: 200)
        ])
        progressView.translatesAutoresizingMaskIntoConstraints = false

        // Add a progress label inside of Progress View (has enough height to show text)
        progressLabel = UILabel()
        progressLabel.font = UIFont.preferredFont(forTextStyle: .callout)
        progressLabel.isHidden = true
        progressView.addSubview(progressLabel)
        NSLayoutConstraint.activate([
            progressLabel.centerXAnchor.constraint(equalTo: self.progressView.centerXAnchor),
            progressLabel.centerYAnchor.constraint(equalTo: self.progressView.centerYAnchor),
        ])
        progressLabel.translatesAutoresizingMaskIntoConstraints = false
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        // Listen to changes to default printer
        defaultPrinterManager.delegates.append(self)

        if currentTheme != Theme.currentTheme() {
            // Theme changed so repaint table now (to prevent quick flash in the UI with the old theme)
            tableView.reloadData()
            currentTheme = Theme.currentTheme()
        }

        refreshNewSelectedPrinter()
        
        applyTheme()
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // Stop listening to changes to default printer
        defaultPrinterManager.remove(defaultPrinterManagerDelegate: self)
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        if #available(iOS 26.0, *), let tabs = tabBarController,
           tabBarConstraint?.isActive != true, view.isDescendant(of: tabs.view) {
            let constraint = tableView.bottomAnchor.constraint(lessThanOrEqualTo: tabs.contentLayoutGuide.bottomAnchor)
            constraint.isActive = true
            tabBarConstraint = constraint
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        for cell in tableView.visibleCells {
            if let indexPath = tableView.indexPath(for: cell) {
                styleCard(cell, at: indexPath)
            }
        }
    }
    
    // MARK: - Table view data source
    
    func numberOfSections(in tableView: UITableView) -> Int {
        return 1
    }
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return files.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let file = files[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "timelapse_cell", for: indexPath)
        let theme = Theme.currentTheme()
        var content = UIListContentConfiguration.subtitleCell()
        content.image = UIImage(systemName: "film")
        content.imageProperties.tintColor = theme.tintColor()
        content.imageProperties.maximumSize = CGSize(width: 30, height: 30)
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20)
        content.text = file.name
        content.textProperties.color = theme.primaryContentColor()
        content.textProperties.numberOfLines = 0
        content.textProperties.lineBreakMode = .byCharWrapping
        content.textProperties.adjustsFontForContentSizeCategory = true
        content.secondaryText = [file.date, file.size].filter { !$0.isEmpty }.joined(separator: "\n")
        content.secondaryTextProperties.color = theme.secondaryContentColor()
        content.secondaryTextProperties.numberOfLines = 0
        content.secondaryTextProperties.lineBreakMode = .byWordWrapping
        content.secondaryTextProperties.adjustsFontForContentSizeCategory = true
        cell.contentConfiguration = content
        return cell
    }

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        styleCard(cell, at: indexPath)
    }

    private func styleCard(_ cell: UITableViewCell, at indexPath: IndexPath) {
        SectionCardRowBackground.apply(to: cell, in: tableView,
                                       firstRow: indexPath.row == 0, lastRow: indexPath.row == files.count - 1)
    }

    private func configureEmptyState() {
        emptyLabel.text = NSLocalizedString("No timelapses yet", comment: "Empty timelapse list")
        emptyLabel.font = .preferredFont(forTextStyle: .body)
        emptyLabel.adjustsFontForContentSizeCategory = true
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        let background = UIView()
        background.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            emptyLabel.leadingAnchor.constraint(equalTo: background.layoutMarginsGuide.leadingAnchor),
            emptyLabel.trailingAnchor.constraint(equalTo: background.layoutMarginsGuide.trailingAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: background.centerYAnchor)
        ])
        tableView.backgroundView = background
        background.isHidden = true
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let file = files[indexPath.row]
                
        if let printer = printerManager.getDefaultPrinter(), let url = URL(string: printer.hostname + file.url) {
            // Create AVPlayerItem object
            let headers = ["X-Api-Key": printer.apiKey]
            let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey" : headers])
            
            if let username = printer.username, let password = printer.password {
                itemDelegate = UIUtils.getAVAssetResourceLoaderDelegate(username: username, password: password)
                asset.resourceLoader.setDelegate(itemDelegate, queue:  DispatchQueue.global(qos: .userInitiated))
            }
            
            let playerItem = AVPlayerItem(asset: asset)
            // Register as an observer of the player item's status property
            playerItem.addObserver(self, forKeyPath: #keyPath(AVPlayerItem.status ), options: [.old, .new], context: nil)
            
            // Create AVPlayer object
            let player = AVPlayer(playerItem: playerItem)            
            
            let playerController = AVPlayerViewController()
            playerController.player = player
            
            present(playerController, animated: true) {
                player.play()
            }
        }
    }
    
    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let file = files[indexPath.row]
        let printerID = printerManager.getDefaultPrinter()?.objectID
        let deleteAction = UIContextualAction(style: .destructive, title: NSLocalizedString("Delete", comment: "Delete action")) { _, _, completionHandler in
            self.showConfirm(message: NSLocalizedString("Do you want to delete this file?", comment: "")) { _ in
                guard self.printerManager.getDefaultPrinter()?.objectID == printerID else {
                    completionHandler(false)
                    return
                }
                self.octoprintClient.deleteTimelapse(timelapse: file) { requested, error, _ in
                    DispatchQueue.main.async {
                        if let error {
                            completionHandler(false)
                            self.showAlert(NSLocalizedString("Warning", comment: ""), message: error.localizedDescription, done: nil)
                            return
                        }
                        if requested, self.printerManager.getDefaultPrinter()?.objectID == printerID {
                            self.displayFiles(self.files.filter { $0.name != file.name })
                        }
                        completionHandler(requested)
                    }
                }
            } no: { _ in
                completionHandler(false)
            }
        }
        deleteAction.image = UIImage(systemName: "trash")

        let shareAction = UIContextualAction(style: .normal, title: NSLocalizedString("Share", comment: "Share action")) { _, _, completionHandler in
            guard self.printerManager.getDefaultPrinter()?.objectID == printerID else {
                completionHandler(false)
                return
            }
            // Display progress bar and reset it to zero
            self.progressView.setProgress(0, animated: false)
            self.progressView.isHidden = false
            self.progressLabel.text = "0 %"
            self.progressLabel.isHidden = false
            // Disable user interaction with the table so it cannot be refreshed or click on another cell to share another video
            tableView.isUserInteractionEnabled = false

            self.octoprintClient.downloadTimelapse(timelapse: file) { (totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) in
                // Update progress bar as download makes progress
                let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : Int64(file.bytes)
                guard total > 0 else { return }
                let progress = min(1, Float(totalBytesWritten) / Float(total))
                DispatchQueue.main.async {
                    self.progressView.setProgress(progress, animated: true)
                    self.progressLabel.text = "\(String(format: "%.1f", (progress * 100))) %"
                }
            } completion: { data, error in
                let fileURL = data?.dataToFile(fileName: file.name)
                DispatchQueue.main.async {
                    self.progressView.isHidden = true
                    self.progressLabel.isHidden = true
                    let canShare = error == nil && fileURL != nil && self.viewIfLoaded?.window != nil
                    tableView.isUserInteractionEnabled = true
                    completionHandler(canShare)
                    if let error {
                        self.showAlert(NSLocalizedString("Warning", comment: ""), message: error.localizedDescription, done: nil)
                        return
                    }
                    guard canShare, let fileURL else { return }
                    let activityViewController = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
                    if let popover = activityViewController.popoverPresentationController {
                        popover.sourceView = tableView
                        let row = self.files.firstIndex { $0 === file }.map { IndexPath(row: $0, section: 0) }
                        let visibleRow = row.map { tableView.rectForRow(at: $0).intersection(tableView.bounds) }
                        let center = CGRect(x: tableView.bounds.midX, y: tableView.bounds.midY, width: 1, height: 1)
                        if let visibleRow, !visibleRow.isEmpty {
                            popover.sourceRect = visibleRow
                        } else {
                            popover.sourceRect = center
                        }
                    }
                    self.present(activityViewController, animated: true)
                }
            }
        }
        shareAction.image = UIImage(systemName: "square.and.arrow.up")
        
        return UISwipeActionsConfiguration(actions: appConfiguration.appLocked() ? [shareAction] : [deleteAction, shareAction])
    }
    
    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey : Any]?, context: UnsafeMutableRawPointer?) {
        if keyPath == #keyPath(AVPlayerItem.status) {
            let status: AVPlayerItem.Status
            
            // Get the status change from the change dictionary
            if let statusNumber = change?[.newKey] as? NSNumber {
                status = AVPlayerItem.Status(rawValue: statusNumber.intValue)!
            } else {
                status = .unknown
            }
            
            // Switch over the status
            switch status {
            case .readyToPlay:
                break
            case .failed:
                NSLog("Player item failed.")
                if let playerItem = object as? AVPlayerItem, let error = playerItem.error {
                    NSLog("Player item error: \(error.localizedDescription)")
//                        self.stopPlaying()
//                    // Display error messages
//                    self.errorMessageLabel.text = error.localizedDescription
//                    self.errorMessageLabel.numberOfLines = 2
//                    self.errorURLButton.setTitle(self.cameraURL, for: .normal)
//                    self.errorMessageLabel.isHidden = false
//                    self.errorURLButton.isHidden = false
                }
            case .unknown:
                NSLog("Player item is not yet ready.")
            @unknown default:
                NSLog("Unkown status: \(status)")
            }
        } else {
            super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)
        }
    }

    // MARK: - DefaultPrinterManagerDelegate
    
    func defaultPrinterChanged() {
        DispatchQueue.main.async {
            self.refreshNewSelectedPrinter()
        }
    }
    
    // MARK: - Refresh functions

    @objc func refreshFiles() {
        loadFiles(done: nil)
    }
    
    // MARK: - Theme functions
    
    fileprivate func applyTheme() {
        let theme = Theme.currentTheme()
        
        // Set background color to the view
        view.backgroundColor = theme.backgroundColor()
        
        // Set color (and text) to refresh control
        if let refreshControl = refreshControl {
            ThemeUIUtils.applyTheme(refreshControl: refreshControl)
        }

        progressLabel.textColor = theme.labelColor()
        emptyLabel.textColor = theme.secondaryContentColor()

        tableView.backgroundColor = theme.backgroundColor()
    }

    // MARK: - Private functions

    fileprivate func loadFiles(delay seconds: Double) {
        // Wait requested seconds before loading files (so SD card has time to be read)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            self.loadFiles(done: nil)
        }
    }
    
    fileprivate func loadFiles(done: (() -> Void)?) {
        // Refreshing files could take some time so show spinner of refreshing
        DispatchQueue.main.async {
            if let refreshControl = self.refreshControl {
                refreshControl.beginRefreshing()
                self.tableView.setContentOffset(CGPoint(x: 0, y: self.tableView.contentOffset.y - refreshControl.frame.size.height), animated: true)
            }
        }
        // Load all files and folders (recursive)
        octoprintClient.timelapses { (result: Array<Timelapse>?, error: Error?, response: HTTPURLResponse) in
            // Update 'files' field inside of main thread to prevent app crash
            DispatchQueue.main.async {
                if let error {
                    self.showAlert(NSLocalizedString("Warning", comment: ""), message: error.localizedDescription, done: nil)
                }
                self.refreshControl?.endRefreshing()
                self.displayFiles(error == nil ? result?.sorted { $0.date > $1.date } : nil)
                // Execute done block when done
                done?()
            }
        }
    }

    func displayFiles(_ result: [Timelapse]?) {
        files = result ?? []
        tableView.backgroundView?.isHidden = result?.isEmpty != true
        tableView.reloadData()
    }

    fileprivate func refreshNewSelectedPrinter() {
        loadFiles(done: nil)
    }
    
    fileprivate func showAlert(_ title: String, message: String, done: (() -> Void)?) {
        UIUtils.showAlert(presenter: self, title: title, message: message, done: done)
    }

    fileprivate func showConfirm(message: String, yes: @escaping (UIAlertAction) -> Void, no: @escaping (UIAlertAction) -> Void) {
        UIUtils.showConfirm(presenter: self, message: message, yes: yes, no: no)
    }
}
