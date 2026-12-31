import CoreData
import UIKit

final class FileMetadataView: UIView {
    static let viewTag = 210

    @IBOutlet private weak var originLabel: UILabel!
    @IBOutlet private weak var dateLabel: UILabel!
    @IBOutlet private weak var sizeLabel: UILabel!

    private struct Layout: Equatable {
        let stacked: Bool
        let showsDate: Bool
        let showsSize: Bool
    }

    private var layout: Layout?
    private var labelConstraints: [NSLayoutConstraint] = []

    override func awakeFromNib() {
        super.awakeFromNib()
        for label in [originLabel!, dateLabel!, sizeLabel!] {
            label.translatesAutoresizingMaskIntoConstraints = false
            label.clipsToBounds = true
        }
        originLabel.setContentCompressionResistancePriority(
            UILayoutPriority(749), for: .horizontal
        )
        dateLabel.setContentCompressionResistancePriority(
            UILayoutPriority(751), for: .horizontal
        )
        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
                (view: FileMetadataView, _: UITraitCollection) in
                view.updateMetadataLayout()
            }
        }
        updateMetadataLayout()
    }

    func configure(for file: PrintFile, color: UIColor) {
        originLabel.text = file.displayOrigin()
        dateLabel.text = file.date?.timeAgoDisplay()
        sizeLabel.text = file.displaySize()
        for label in [originLabel!, dateLabel!, sizeLabel!] {
            label.textColor = color
        }
        updateMetadataLayout()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if #unavailable(iOS 17.0), originLabel != nil {
            updateMetadataLayout()
        }
    }

    private func updateMetadataLayout() {
        let nextLayout = Layout(
            stacked: traitCollection.preferredContentSizeCategory.isAccessibilityCategory,
            showsDate: dateLabel.text?.isEmpty == false,
            showsSize: sizeLabel.text?.isEmpty == false
        )
        guard nextLayout != layout else { return }
        layout = nextLayout

        dateLabel.isHidden = !nextLayout.showsDate
        sizeLabel.isHidden = !nextLayout.showsSize
        let labels = [originLabel!, dateLabel!, sizeLabel!].filter { !$0.isHidden }
        for label in labels {
            label.numberOfLines = nextLayout.stacked ? 0 : 1
            label.lineBreakMode = nextLayout.stacked ? .byWordWrapping : .byTruncatingTail
        }
        dateLabel.textAlignment = nextLayout.stacked ? .natural : .center
        sizeLabel.textAlignment = nextLayout.stacked ? .natural : .right

        NSLayoutConstraint.deactivate(labelConstraints)
        if nextLayout.stacked {
            labelConstraints = labels.flatMap { [
                $0.leadingAnchor.constraint(equalTo: leadingAnchor),
                $0.trailingAnchor.constraint(equalTo: trailingAnchor)
            ] }
            labelConstraints += zip(labels, labels.dropFirst()).map { previous, label in
                label.topAnchor.constraint(equalTo: previous.bottomAnchor, constant: 2)
            }
            labelConstraints.append(labels.last!.bottomAnchor.constraint(equalTo: bottomAnchor))
        } else {
            labelConstraints = [
                originLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
                originLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
                originLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
            ]
            for label in labels.dropFirst() {
                labelConstraints.append(label.centerYAnchor.constraint(equalTo: originLabel.centerYAnchor))
            }
            if nextLayout.showsDate {
                labelConstraints += [
                    dateLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
                    dateLabel.leadingAnchor.constraint(greaterThanOrEqualTo: originLabel.trailingAnchor, constant: 15),
                    dateLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
                ]
            }
            if nextLayout.showsSize {
                let precedingLabel = nextLayout.showsDate ? dateLabel! : originLabel!
                labelConstraints += [
                    sizeLabel.leadingAnchor.constraint(
                        greaterThanOrEqualTo: precedingLabel.trailingAnchor,
                        constant: nextLayout.showsDate ? 5 : 15
                    ),
                    sizeLabel.trailingAnchor.constraint(equalTo: trailingAnchor)
                ]
            }
        }
        labelConstraints.append(originLabel.topAnchor.constraint(equalTo: topAnchor))
        NSLayoutConstraint.activate(labelConstraints)
    }
}

/// A thumbnail request belongs to one configuration of a reused file-list row.
final class FileThumbnailImageView: UIImageView {
    private static let iconConfiguration = UIImage.SymbolConfiguration(pointSize: 24, weight: .regular)
    private var requestID: UUID?

    func configureFolder(tint: UIColor) {
        showIcon("folder", tint: tint)
    }

    func configure(for file: PrintFile, client: OctoPrintClient, tint: UIColor) {
        let isModel = file.isModel()
        showIcon(isModel ? "cube" : "doc.text", tint: tint)
        guard let thumbnail = file.thumbnail else { return }

        let currentRequest = UUID()
        requestID = currentRequest
        client.getThumbnailImage(thumbnail) { [weak self] data, _, _ in
            guard let data, let thumbnailImage = UIImage(data: data) else { return }
            DispatchQueue.main.async {
                guard let self, self.requestID == currentRequest,
                      let resized = thumbnailImage.resizeWithWidth(width: 48) else { return }
                self.contentMode = .scaleAspectFit
                self.image = resized.withRenderingMode(.alwaysOriginal)
            }
        }
    }

    private func showIcon(_ symbolName: String, tint: UIColor) {
        requestID = nil
        tintColor = tint
        contentMode = .center
        image = UIImage(systemName: symbolName, withConfiguration: Self.iconConfiguration)
    }
}

class FilesTreeViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UIPopoverPresentationControllerDelegate, DefaultPrinterManagerDelegate, UISearchBarDelegate, FileUploadHosting {
    
    private var currentTheme: Theme.ThemeChoice!

    lazy var printerManager: PrinterManager = { return (UIApplication.shared.delegate as! AppDelegate).printerManager! }()
    lazy var octoprintClient: OctoPrintClient = { return (UIApplication.shared.delegate as! AppDelegate).octoprintClient }()
    lazy var appConfiguration: AppConfiguration = { return (UIApplication.shared.delegate as! AppDelegate).appConfiguration }()
    lazy var defaultPrinterManager: DefaultPrinterManager = { return (UIApplication.shared.delegate as! AppDelegate).defaultPrinterManager }()
    var presentConfirmation = UIUtils.showConfirm

    @IBOutlet weak var tableView: UITableView!
    @IBOutlet weak var searchBar: UISearchBar!
    @IBOutlet weak var sortByTextLabel: UILabel!
    @IBOutlet weak var sortByControl: UISegmentedControl!
    @IBOutlet weak var refreshSDButton: UIButton!
    var refreshControl: UIRefreshControl?

    // Gestures to switch between printers
    var swipeLeftGestureRecognizer : UISwipeGestureRecognizer!
    var swipeRightGestureRecognizer : UISwipeGestureRecognizer!
    private var coreDataAppearanceDeferred = false
    private var coreDataAppearanceSetupActive = false
    private var sortControlsTabBarConstraint: NSLayoutConstraint?
    private var filesPrinterID: NSManagedObjectID?
    private var filesPrinterGeneration = 0
    private var filesRequestID = 0
    private var filesLoadCompletion: ((FilesLoadResult) -> Void)?
    private var rootDeletions: [FileTarget: RootDeletion] = [:]

    var selectedPrinterID: NSManagedObjectID? {
        printerManager.getDefaultPrinter()?.objectID
    }

    private var filesBelongToSelectedPrinter: Bool {
        filesPrinterID == selectedPrinterID
    }

    var files: Array<PrintFile> = Array()
    var searching: Bool = false
    var searchedFiles: Array<PrintFile> = Array()

    override func viewDidLoad() {
        super.viewDidLoad()
        
        // Remember current theme so we know when to repaint
        currentTheme = Theme.currentTheme()

        // Create, configure and add UIRefreshControl to table view
        refreshControl = UIRefreshControl()
        tableView.addSubview(refreshControl!)
        tableView.alwaysBounceVertical = true
        tableView.separatorStyle = .none
        tableView.contentInsetAdjustmentBehavior = .never
        self.refreshControl?.addTarget(self, action: #selector(refreshFiles), for: UIControl.Event.valueChanged)
        
        // Listen to search bar events
        self.searchBar.delegate = self
        configureRefreshSDButton()
        
        // Update sort control based on user preferences for sorting
        var selectIndex = 0
        switch PrintFile.defaultSortCriteria() {
        case PrintFile.SortBy.alphabetical:
            selectIndex = 0
        case PrintFile.SortBy.uploadDate:
            selectIndex = 1
        case PrintFile.SortBy.lastPrintDate:
            selectIndex = 2
        }
        sortByControl.selectedSegmentIndex = selectIndex
        
        // Check if we should hide sortByTextLabel due to small screen
        let devicePortrait = SceneInterfaceOrientation.isPortrait(from: view.window)
        let screenHeight = devicePortrait ? UIScreen.main.bounds.height : UIScreen.main.bounds.width
        if screenHeight <= 568 {
            // iPhone 5, 5s, 5c, SE
            sortByTextLabel.isHidden = true
        }

        NotificationCenter.default.addObserver(self, selector: #selector(coreDataDidBecomeReady), name: AppDelegate.coreDataReadyNotification, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard (UIApplication.shared.delegate as! AppDelegate).isCoreDataReady else {
            coreDataAppearanceDeferred = true
            return
        }
        configureForCoreDataReadyAppearance()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        if #available(iOS 26.0, *), let tabs = tabBarController,
           sortControlsTabBarConstraint?.isActive != true, view.isDescendant(of: tabs.view) {
            let constraint = sortByControl.bottomAnchor.constraint(
                lessThanOrEqualTo: tabs.contentLayoutGuide.bottomAnchor, constant: -5
            )
            constraint.isActive = true
            sortControlsTabBarConstraint = constraint
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        for cell in tableView.visibleCells {
            if let indexPath = tableView.indexPath(for: cell) {
                styleFileCard(for: cell, at: indexPath)
            }
        }
    }

    @objc private func coreDataDidBecomeReady() {
        guard coreDataAppearanceDeferred else {
            return
        }
        coreDataAppearanceDeferred = false
        configureForCoreDataReadyAppearance()
    }

    private func configureForCoreDataReadyAppearance() {
        if !coreDataAppearanceSetupActive {
            // Listen to changes to default printer
            defaultPrinterManager.delegates.append(self)
            // Add gestures to capture swipes and taps on navigation bar
            addNavBarGestures()
            coreDataAppearanceSetupActive = true
        }

        if currentTheme != Theme.currentTheme() {
            // Theme changed so repaint table now (to prevent quick flash in the UI with the old theme)
            tableView.reloadData()
            currentTheme = Theme.currentTheme()
        }

        refreshNewSelectedPrinter()
        
        ThemeUIUtils.applyTheme(table: tableView, staticCells: false)
        applyTheme()
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        coreDataAppearanceDeferred = false
        guard (UIApplication.shared.delegate as! AppDelegate).isCoreDataReady else {
            return
        }
        guard coreDataAppearanceSetupActive else {
            return
        }
        // Stop listening to changes to default printer
        defaultPrinterManager.remove(defaultPrinterManagerDelegate: self)
        // Remove gestures that capture swipes and taps on navigation bar
        removeNavBarGestures()
        coreDataAppearanceSetupActive = false
    }
    
    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        // Dispose of any resources that can be recreated.
    }
    

    // MARK: - Table view data source
    
    func numberOfSections(in tableView: UITableView) -> Int {
        return 1
    }
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return searching ? searchedFiles.count : files.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let theme = Theme.currentTheme()
        let textColor = theme.textColor()
        
        let files = searching ? searchedFiles : self.files
        let file = files[indexPath.row]
        
        if file.isFolder() {
            let cell = tableView.dequeueReusableCell(withIdentifier: "folder_cell", for: indexPath)
            if let fileLabel = cell.viewWithTag(100) as? UILabel {
                fileLabel.text = file.display
                fileLabel.textColor = theme.primaryContentColor()
            }
            if let icon = cell.viewWithTag(50) as? FileThumbnailImageView {
                icon.configureFolder(tint: theme.tintColor())
            }
            
            return cell
        }
        
        let cell = tableView.dequeueReusableCell(withIdentifier: "file_cell", for: indexPath)
        if let fileLabel = cell.viewWithTag(100) as? UILabel {
            fileLabel.text = file.display
            if let success = file.lastSuccessfulPrint {
                fileLabel.textColor = success ? UIColor(red: 70/255, green: 136/255, blue: 71/255, alpha: 1.0) : UIColor(red: 185/255, green: 74/255, blue: 72/255, alpha: 1.0)
            } else {
                // Use theme color since there is no info about last successful print
                fileLabel.textColor = theme.primaryContentColor()
            }
        }
        let metadata = cell.viewWithTag(FileMetadataView.viewTag) as? FileMetadataView
        metadata?.configure(for: file, color: textColor)
        if let imageView = cell.viewWithTag(50) as? FileThumbnailImageView {
            imageView.configure(for: file, client: octoprintClient, tint: textColor)
        }

        return cell
    }
    
    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let visibleFiles = searching ? searchedFiles : files
        guard visibleFiles.indices.contains(indexPath.row), !appConfiguration.appLocked(),
              visibleFiles[indexPath.row].canBeDeleted(), let target = fileTarget(for: visibleFiles[indexPath.row]) else {
            return UISwipeActionsConfiguration(actions: [])
        }
        let deleteAction = UIContextualAction(style: .destructive, title: NSLocalizedString("Delete", comment: "Delete action")) { _, _, completionHandler in
            self.presentConfirmation(self, NSLocalizedString("Do you want to delete this file?", comment: ""), { _ in
                completionHandler(self.deleteFile(target))
            }, { _ in
                completionHandler(false)
            })
        }
        deleteAction.image = UIImage(systemName: "trash")
        return UISwipeActionsConfiguration(actions: [deleteAction])
    }
    
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        ThemeUIUtils.themeCell(cell: cell)
        styleFileCard(for: cell, at: indexPath)
    }

    private func styleFileCard(for cell: UITableViewCell, at indexPath: IndexPath) {
        SectionCardRowBackground.apply(to: cell, in: tableView, firstRow: indexPath.row == 0,
                                       lastRow: indexPath.row == tableView.numberOfRows(inSection: indexPath.section) - 1)
    }
    
    // MARK: - Unwind operations

    @IBAction func backFromPrint(_ sender: UIStoryboardSegue) {
        guard let details = sender.source as? FileDetailsViewController,
              let target = details.fileTarget,
              files.contains(where: { target.matches($0) && $0.canBePrinted() }) else { return }
        requestPrint(of: target) { [weak self] message in
            self?.showAlert(NSLocalizedString("Warning", comment: ""), message: message, done: nil)
        }
    }

    @IBAction func backFromDelete(_ sender: UIStoryboardSegue) {
        guard let details = sender.source as? FileDetailsViewController, details.fileBelongsToSelectedPrinter,
              let target = details.fileTarget else { return }
        _ = deleteFile(target)
    }
    
    @IBAction func gobackToRootFolder(_ sender: UIStoryboardSegue) {
        // Files have been refreshed so just update UI
        self.tableView.reloadData()
    }
    
    func handleFinishedFileUpload(_ controller: FileUploadViewController) {
        guard controller.uploaded, uploadBelongsToSelectedPrinter(controller) else { return }
        if controller.selectedLocation == CloudFilesManager.Location.SDCard {
            // File is in OctoPrint and is being copied to SD Card so send user to main page
            presentUploadAlert(for: controller, title: NSLocalizedString("SD Card", comment: ""), message: NSLocalizedString("File is being copied to SD Card", comment: ""), done: { [weak self] in
                guard let self, self.uploadBelongsToSelectedPrinter(controller) else { return }
                self.tabBarController?.selectedIndex = 0
            })
        } else {
            // Refresh files since file was uploaded
            self.loadFiles(done: nil)
        }
    }

    func showFileUploadFailure(_ controller: FileUploadViewController, message: String) {
        guard uploadBelongsToSelectedPrinter(controller) else { return }
        presentUploadAlert(for: controller, title: NSLocalizedString("Upload failed", comment: ""), message: message, done: nil)
    }

    func presentUploadAlert(for controller: FileUploadViewController,
                            preferredPresenter: UIViewController? = nil,
                            title: String,
                            message: String,
                            done: (() -> Void)?) {
        DispatchQueue.main.async { [weak self, weak preferredPresenter] in
            guard let self, self.uploadBelongsToSelectedPrinter(controller) else { return }
            let presenter: UIViewController
            if let preferredPresenter, preferredPresenter.viewIfLoaded?.window != nil {
                presenter = preferredPresenter
            } else {
                presenter = self.uploadAlertPresenter
            }
            self.presentFileAlert(from: presenter, title: title, message: message, done: done)
        }
    }

    func uploadBelongsToSelectedPrinter(_ controller: FileUploadViewController) -> Bool {
        isCurrentPrinterIdentity(controller.uploadPrinterIdentity)
    }

    private func presentFileAlert(from presenter: UIViewController, title: String, message: String, done: (() -> Void)? = nil) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NSLocalizedString("Dismiss", comment: ""), style: .default) { _ in
            done?()
        })
        presenter.present(alert, animated: true, completion: nil)
    }

    func showFilesWarning(_ message: String, from sender: UIViewController? = nil, done: (() -> Void)? = nil) {
        guard let presenter = navigationController?.topViewController,
              sender == nil || presenter === sender,
              presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil else { return }
        presentFileAlert(from: presenter, title: NSLocalizedString("Warning", comment: ""), message: message, done: done)
    }

    private var uploadAlertPresenter: UIViewController {
        if viewIfLoaded?.window != nil {
            return self
        }
        if let tabBarController, tabBarController.viewIfLoaded?.window != nil {
            return tabBarController
        }
        return self
    }
    
    // MARK: - Navigation

    // In a storyboard-based application, you will often want to do a little preparation before navigation
    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        let files = searching ? searchedFiles : self.files
        if segue.identifier == "gotoFileDetails" {
            if let controller = segue.destination as? FileDetailsViewController,
               let row = tableView.indexPathForSelectedRow?.row, files.indices.contains(row) {
                controller.configure(file: files[row], in: self)
            }
        } else if segue.identifier == "gotoFolder" {
            if let controller = segue.destination as? FolderViewController, let identity = currentPrinterIdentity,
               let row = tableView.indexPathForSelectedRow?.row, files.indices.contains(row), files[row].isFolder() {
                controller.configure(folder: files[row], in: self, printerIdentity: identity)
            }
        } else if segue.identifier == "gotoUploadLocation" {
            if let controller = segue.destination as? FileUploadViewController {
                controller.popoverPresentationController!.delegate = self
                controller.prepareToPresent(from: self, in: nil, printerIdentity: currentPrinterIdentity)
            }
        }
    }

    // MARK: - UIPopoverPresentationControllerDelegate
    
    func adaptivePresentationStyle(for controller: UIPresentationController) -> UIModalPresentationStyle {
        return UIModalPresentationStyle.none
    }
    
    // We need to add this so it works on iPhone plus in landscape mode
    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle {
        return UIModalPresentationStyle.none
    }
    
    func popoverPresentationController(_ popover: UIPopoverPresentationController,
                                       willRepositionPopoverTo rect: UnsafeMutablePointer<CGRect>,
                                       in view: AutoreleasingUnsafeMutablePointer<UIView>) {
        if #available(iOS 26.0, *), popover.presentedViewController is FileUploadViewController,
           let bar = navigationController?.navigationBar {
            view.pointee = bar
            rect.pointee = FileUploadViewController.anchorRect(in: bar)
        }
    }

    // MARK: - DefaultPrinterManagerDelegate
    
    func defaultPrinterChanged() {
        DispatchQueue.main.async {
            self.refreshNewSelectedPrinter()
        }
    }
    
    // MARK: - UISearchBarDelegate
    
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        searching = !searchText.isEmpty
        updatedSearchedFiles(searchText)
        tableView.reloadData()
    }
    
    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        // Hide keyboard but leave cancel button enabled (if there is search text)
        searchBar.endEditing(true)
    }
    
    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        searching = false
        updatedSearchedFiles("")
        searchBar.text = ""
        searchBar.endEditing(true)
        tableView.reloadData()
    }
    
    // MARK: - Button actions

    // Initialize SD card if needed and refresh files from SD card
    @IBAction func refreshSDCard(_ sender: Any) {
        guard let identity = currentPrinterIdentity else { return }
        octoprintClient.refreshSD(onPrinter: identity.printerID) { [weak self] success, _, response in
            DispatchQueue.main.async {
                guard let self, self.isCurrentPrinterIdentity(identity) else { return }
                if success {
                    self.reloadFilesAfterSDRefresh(for: identity)
                } else if response.statusCode == 409 {
                    self.octoprintClient.initSD(onPrinter: identity.printerID) { [weak self] success, _, _ in
                        DispatchQueue.main.async {
                            guard let self, self.isCurrentPrinterIdentity(identity) else { return }
                            if success {
                                self.reloadFilesAfterSDRefresh(for: identity)
                            } else {
                                self.showFilesWarning(NSLocalizedString("Failed to initialize SD card", comment: ""))
                            }
                        }
                    }
                } else {
                    self.showFilesWarning(NSLocalizedString("Failed to refresh SD card", comment: ""))
                }
            }
        }
    }
    
    @IBAction func sortByChanged(_ sender: Any) {
        // Sort by new criteria
        if sortByControl.selectedSegmentIndex == 0 {
            files = PrintFile.resort(rootFiles: files, sortBy: PrintFile.SortBy.alphabetical)
            searchedFiles = PrintFile.resort(rootFiles: searchedFiles, sortBy: PrintFile.SortBy.alphabetical)
        } else if sortByControl.selectedSegmentIndex == 1 {
            files = PrintFile.resort(rootFiles: files, sortBy: PrintFile.SortBy.uploadDate)
            searchedFiles = PrintFile.resort(rootFiles: searchedFiles, sortBy: PrintFile.SortBy.uploadDate)
        } else {
            files = PrintFile.resort(rootFiles: files, sortBy: PrintFile.SortBy.lastPrintDate)
            searchedFiles = PrintFile.resort(rootFiles: searchedFiles, sortBy: PrintFile.SortBy.lastPrintDate)
        }
        // Refresh UI
        tableView.reloadData()
    }
    
    // MARK: - Refresh functions

    @objc func refreshFiles() {
        loadFiles(done: nil)
    }
    
    enum FolderRefreshResult {
        case updated(PrintFile)
        case missing
        case failed(String)
        case cancelled
    }

    func refreshFolderFiles(folder: PrintFile, callback: @escaping (FolderRefreshResult) -> Void) {
        loadFiles { result in
            switch result {
            case .loaded(let newFiles):
                for file in newFiles {
                    if let found = file.locate(file: folder) {
                        callback(.updated(found))
                        return
                    }
                }
                callback(.missing)
            case .failed(let message):
                callback(.failed(message))
            case .cancelled:
                callback(.cancelled)
            }
        }
    }
    
    // MARK: - Theme functions

    private func configureRefreshSDButton() {
        let title = refreshSDButton.title(for: .normal) ?? "SD"
        refreshSDButton.setImage(nil, for: .normal)
        refreshSDButton.setTitle(nil, for: .normal)
        let symbol = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: "arrow.clockwise", withConfiguration: symbol)
        config.title = title
        config.imagePadding = 4
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2)
        config.background = UIBackgroundConfiguration.clear()
        config.baseBackgroundColor = .clear
        refreshSDButton.configuration = config
    }
    
    fileprivate func applyTheme() {
        let theme = Theme.currentTheme()
        let textLabelColor = theme.labelColor()
        let tintColor = theme.tintColor()

        // Set background color to the view
        view.backgroundColor = theme.backgroundColor()
        tableView.backgroundColor = theme.backgroundColor()
        // Set background color to the refresh SD button
        refreshSDButton.tintColor = tintColor
        if var config = refreshSDButton.configuration {
            config.baseForegroundColor = tintColor
            refreshSDButton.configuration = config
        } else {
            refreshSDButton.setTitleColor(tintColor, for: .normal)
        }
        // Set color (and text) to refresh control
        if let refreshControl = refreshControl {
            ThemeUIUtils.applyTheme(refreshControl: refreshControl)
        }
        // Set background color to the sort control
        sortByTextLabel.textColor = textLabelColor
        sortByControl.tintColor = tintColor
        // Theme search bar
        searchBar.barTintColor = theme.backgroundColor()
        ThemeUIUtils.styleSearchBarButtons()
        let searchTextField = self.searchBar.searchTextField
        searchTextField.textColor = theme.primaryContentColor()
        if let iconView = searchTextField.leftView {
            iconView.tintColor = textLabelColor
        }
    }

    // MARK: - Private - Navigation Bar Gestures

    fileprivate func addNavBarGestures() {
        guard swipeLeftGestureRecognizer == nil else {
            return
        }
        // Add gesture when we swipe from right to left
        swipeLeftGestureRecognizer = UISwipeGestureRecognizer(target: self, action: #selector(navigationBarSwiped(_:)))
        swipeLeftGestureRecognizer.direction = .left
        navigationController?.navigationBar.addGestureRecognizer(swipeLeftGestureRecognizer)
        swipeLeftGestureRecognizer.cancelsTouchesInView = false
        
        // Add gesture when we swipe from left to right
        swipeRightGestureRecognizer = UISwipeGestureRecognizer(target: self, action: #selector(navigationBarSwiped(_:)))
        swipeRightGestureRecognizer.direction = .right
        navigationController?.navigationBar.addGestureRecognizer(swipeRightGestureRecognizer)
        swipeRightGestureRecognizer.cancelsTouchesInView = false
    }

    fileprivate func removeNavBarGestures() {
        // Remove gesture when we swipe from right to left
        if let swipeLeftGestureRecognizer = swipeLeftGestureRecognizer {
            navigationController?.navigationBar.removeGestureRecognizer(swipeLeftGestureRecognizer)
        }
        
        // Remove gesture when we swipe from left to right
        if let swipeRightGestureRecognizer = swipeRightGestureRecognizer {
            navigationController?.navigationBar.removeGestureRecognizer(swipeRightGestureRecognizer)
        }
        swipeLeftGestureRecognizer = nil
        swipeRightGestureRecognizer = nil
    }

    @objc fileprivate func navigationBarSwiped(_ gesture: UIGestureRecognizer) {
        // Change default printer
        let direction: DefaultPrinterManager.SwipeDirection = gesture == swipeLeftGestureRecognizer ? .left : .right
        defaultPrinterManager.navigationBarSwiped(direction: direction)
    }

    // MARK: - Private functions

    private func reloadFilesAfterSDRefresh(for identity: PrinterIdentity) {
        // Give OctoPrint time to read the SD card before asking for its files.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.isCurrentPrinterIdentity(identity) else { return }
            self.loadFiles(done: nil)
        }
    }
    
    private enum FilesLoadResult {
        case loaded([PrintFile])
        case failed(String)
        case cancelled
    }

    private func loadFiles(done: ((FilesLoadResult) -> Void)?) {
        let printer = printerManager.getDefaultPrinter()
        let printerID = printer?.objectID
        clearFilesIfPrinterChanged(to: printerID)
        filesRequestID += 1
        let requestID = filesRequestID
        completeFilesLoad(with: .cancelled)
        filesLoadCompletion = done
        // Refreshing files could take some time so show spinner of refreshing
        DispatchQueue.main.async {
            guard self.filesRequestID == requestID, self.selectedPrinterID == printerID else { return }
            if let refreshControl = self.refreshControl {
                refreshControl.beginRefreshing()
                self.tableView.setContentOffset(CGPoint(x: 0, y: self.tableView.contentOffset.y - refreshControl.frame.size.height), animated: true)
            }
        }
        // Load all files and folders (recursive)
        let handleFilesResponse: (NSObject?, Error?, HTTPURLResponse) -> Void = { (result: NSObject?, error: Error?, response: HTTPURLResponse) in
            var newFiles: Array<PrintFile> = Array()
            // OctoPrint uses 'files' for the root and 'children' inside folders.
            let listing = (result as? NSDictionary)?["files"] as? NSArray
            if error == nil, let listing {
                let trashRegEx = "^trash[-\\w]+~1\\/.+"
                let trashTest = NSPredicate(format: "SELF MATCHES %@", trashRegEx)

                for case let file as NSDictionary in listing {
                    let printFile = PrintFile()
                    printFile.parse(json: file)

                    // Ignore files that are in the trash
                    if let path = printFile.path, trashTest.evaluate(with: path) {
                        continue
                    }

                    if self.appConfiguration.filesOnlyGCode() && printFile.isModel() {
                        continue
                    }

                    newFiles.append(printFile)
                }

                newFiles = PrintFile.sort(files: newFiles, sortBy: nil)
            }
            // Refresh table (even if there was an error so it is empty)
            DispatchQueue.main.async {
                guard self.filesRequestID == requestID else { return }
                guard self.selectedPrinterID == printerID else {
                    self.refreshControl?.endRefreshing()
                    self.completeFilesLoad(with: .cancelled)
                    return
                }
                self.refreshControl?.endRefreshing()
                if self.filesLoadCompletion != nil, error != nil || response.statusCode != 200 || listing == nil {
                    // The folder owns this refresh. Keep the last good list and let it display the error.
                    let message = error?.localizedDescription ?? NSLocalizedString("Failed to refresh files", comment: "File list refresh failed")
                    self.completeFilesLoad(with: .failed(message))
                    return
                }
                self.rootDeletions = self.rootDeletions.filter { !$0.value.canAppear(in: requestID) }
                if !self.rootDeletions.isEmpty {
                    newFiles.removeAll { file in self.rootDeletions.keys.contains { $0.matches(file) } }
                }
                self.files = newFiles
                // Refresh searched files
                self.updatedSearchedFiles(self.searchBar.text ?? "")
                self.tableView.reloadData()
                if let error {
                    self.showAlert(NSLocalizedString("Warning", comment: ""), message: error.localizedDescription, done: nil)
                }
                self.completeFilesLoad(with: .loaded(self.files))
            }
        }
        var started = octoprintClient.files(forPrinter: printerID, callback: handleFilesResponse)
        if !started, let printer, let printerID {
            // Settings/CloudKit can select a new default printer without visiting Panel first.
            // Connect to that printer so the printer-bound files request can proceed.
            octoprintClient.connectToServer(printer: printer)
            if self.filesRequestID == requestID, self.selectedPrinterID == printerID {
                started = octoprintClient.files(forPrinter: printerID, callback: handleFilesResponse)
            }
        }
        if !started {
            filesRequestID += 1
            refreshControl?.endRefreshing()
            completeFilesLoad(with: .cancelled)
        }
    }

    private func completeFilesLoad(with result: FilesLoadResult) {
        let completion = filesLoadCompletion
        filesLoadCompletion = nil
        completion?(result)
    }

    struct PrinterIdentity: Hashable {
        let printerID: NSManagedObjectID
        fileprivate let printerGeneration: Int

        fileprivate init(printerID: NSManagedObjectID, printerGeneration: Int) {
            self.printerID = printerID
            self.printerGeneration = printerGeneration
        }
    }

    var currentPrinterIdentity: PrinterIdentity? {
        guard filesBelongToSelectedPrinter, let printerID = filesPrinterID else { return nil }
        return PrinterIdentity(printerID: printerID, printerGeneration: filesPrinterGeneration)
    }

    func isCurrentPrinterIdentity(_ identity: PrinterIdentity?) -> Bool {
        guard let identity else { return false }
        return identity == currentPrinterIdentity
    }

    struct FileTarget: Hashable {
        let origin: String
        let path: String
        fileprivate let printerIdentity: PrinterIdentity

        var printerID: NSManagedObjectID { printerIdentity.printerID }

        func matches(_ file: PrintFile) -> Bool {
            file.origin == origin && file.path == path
        }
    }

    private enum RootDeletion {
        case pending
        case completed(whileRequest: Int)

        func canAppear(in requestID: Int) -> Bool {
            // Only a list requested after the server acknowledged deletion may show this path again.
            if case .completed(let overlappingRequest) = self {
                return requestID > overlappingRequest
            }
            return false
        }
    }

    func fileTarget(for file: PrintFile) -> FileTarget? {
        fileTarget(for: file, printerIdentity: currentPrinterIdentity)
    }

    func fileTarget(for file: PrintFile, printerIdentity: PrinterIdentity?) -> FileTarget? {
        guard let printerIdentity, isCurrentPrinterIdentity(printerIdentity),
              let origin = file.origin, let path = file.path else { return nil }
        return FileTarget(origin: origin, path: path, printerIdentity: printerIdentity)
    }

    func isCurrentFileTarget(_ target: FileTarget) -> Bool {
        isCurrentPrinterIdentity(target.printerIdentity)
    }

    func requestPrint(of target: FileTarget, onFailure: @escaping (String) -> Void) {
        guard isCurrentFileTarget(target), !appConfiguration.appLocked() else { return }
        octoprintClient.printFile(origin: target.origin, path: target.path, onPrinter: target.printerID) { [weak self] success, _, response in
            DispatchQueue.main.async {
                guard let self, self.isCurrentFileTarget(target) else { return }
                if success {
                    self.tabBarController?.selectedIndex = 0
                } else if response.statusCode == 409 {
                    onFailure(NSLocalizedString("Printer not operational", comment: ""))
                } else if response.statusCode == 415 {
                    onFailure(NSLocalizedString("Cannot print this file type", comment: ""))
                } else {
                    onFailure(NSLocalizedString("Failed to request to print file", comment: ""))
                }
            }
        }
    }

    func requestDeletion(of target: FileTarget, onSuccess: (() -> Void)? = nil, onFailure: @escaping (String) -> Void) -> Bool {
        guard isCurrentFileTarget(target), !appConfiguration.appLocked() else { return false }
        return octoprintClient.deleteFile(origin: target.origin, path: target.path, fromPrinter: target.printerID) { [weak self] success, _, response in
            guard !success || onSuccess != nil else { return }
            DispatchQueue.main.async {
                guard self?.isCurrentFileTarget(target) == true else { return }
                if success {
                    onSuccess?()
                    return
                }
                let message = response.statusCode == 409 ? NSLocalizedString("File currently being printed", comment: "") : NSLocalizedString("Failed to delete file", comment: "")
                onFailure(message)
            }
        }
    }

    private func deleteFile(_ target: FileTarget) -> Bool {
        guard let index = files.firstIndex(where: { target.matches($0) && $0.canBeDeleted() }) else { return false }
        let file = files[index]
        let started = requestDeletion(of: target, onSuccess: { [weak self] in
            guard let self else { return }
            self.rootDeletions[target] = .completed(whileRequest: self.filesRequestID)
        }) { [weak self] message in
            guard let self else { return }
            self.rootDeletions.removeValue(forKey: target)
            if !self.files.contains(where: target.matches) {
                self.files = PrintFile.sort(files: self.files + [file], sortBy: nil)
                self.updatedSearchedFiles(self.searchBar.text ?? "")
                self.tableView.reloadData()
            }
            self.showFilesWarning(message, done: { [weak self] in
                guard let self, self.isCurrentFileTarget(target) else { return }
                self.loadFiles(done: nil)
            })
        }
        guard started else { return false }
        rootDeletions[target] = .pending
        files.remove(at: index)
        updatedSearchedFiles(searchBar.text ?? "")
        tableView.reloadData()
        return true
    }
    
    fileprivate func refreshNewSelectedPrinter() {
        if let printer = printerManager.getDefaultPrinter() {
            // Update window title to Camera name
            navigationItem.title = printer.name
            
            // Only enable refresh SD buttom if printer has an SD card
            refreshSDButton.isEnabled = printer.sdSupport && !appConfiguration.appLocked()
            
            loadFiles(done: nil)
        } else {
            clearFilesIfPrinterChanged(to: nil)
        }
    }

    private func clearFilesIfPrinterChanged(to printerID: NSManagedObjectID?) {
        guard filesPrinterID != printerID else { return }
        filesPrinterID = printerID
        filesPrinterGeneration += 1
        filesRequestID += 1
        completeFilesLoad(with: .cancelled)
        rootDeletions.removeAll()
        files.removeAll()
        updatedSearchedFiles(searchBar.text ?? "")
        refreshControl?.endRefreshing()
        tableView.reloadData()
    }
    
    fileprivate func updatedSearchedFiles(_ searchText: String) {
        if searchText.isEmpty {
            searchBar.setShowsCancelButton(false, animated: false)
            searchedFiles = Array()
        } else {
            searchBar.setShowsCancelButton(true, animated: false)
            searchedFiles = files.filter { $0.display.lowercased().contains(searchText.lowercased()) }
        }
    }
    
    fileprivate func showAlert(_ title: String, message: String, done: (() -> Void)?) {
        UIUtils.showAlert(presenter: self, title: title, message: message, done: done)
    }

}
