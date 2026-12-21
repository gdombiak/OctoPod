import UIKit

class PrintersTableViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, CloudKitPrinterDelegate, UIPopoverPresentationControllerDelegate {

    private var currentTheme: Theme.ThemeChoice!

    let printerManager: PrinterManager = { return (UIApplication.shared.delegate as! AppDelegate).printerManager! }()
    let cloudKitPrinterManager: CloudKitPrinterManager = { return (UIApplication.shared.delegate as! AppDelegate).cloudKitPrinterManager }()
    let appConfiguration: AppConfiguration = { return (UIApplication.shared.delegate as! AppDelegate).appConfiguration }()
    let watchSessionManager: WatchSessionManager = { return (UIApplication.shared.delegate as! AppDelegate).watchSessionManager }()

    @IBOutlet weak var tableView: UITableView!
    @IBOutlet private var addPrinterButton: UIBarButtonItem!
    
    private var lockedAddButton: UIBarButtonItem!
    private lazy var reorderButton: UIBarButtonItem = {
        let button = UIBarButtonItem(image: UIImage(systemName: "arrow.up.arrow.down"), style: .plain,
                                     target: self, action: #selector(reorderClicked(_:)))
        button.accessibilityLabel = NSLocalizedString("Reorder Printers", comment: "")
        return button
    }()
    private lazy var doneReorderingButton = UIBarButtonItem(title: NSLocalizedString("Done", comment: ""),
                                                           style: .plain, target: self,
                                                           action: #selector(reorderClicked(_:)))

    var printers: [Printer] = []
    
    override func viewDidLoad() {
        super.viewDidLoad()

        // Remember current theme so we know when to repaint
        currentTheme = Theme.currentTheme()

        lockedAddButton = UIBarButtonItem(image: UIImage(systemName: "lock.fill"), style: .plain, target: nil, action: nil)
        lockedAddButton.isEnabled = false
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        currentTheme = Theme.currentTheme()
        ThemeUIUtils.applyInterfaceStyle(to: self)
        ThemeUIUtils.applyTheme(table: tableView, staticCells: false)
        view.backgroundColor = currentTheme.backgroundColor()

        // Listen to events when printers get updated from iCloud information
        cloudKitPrinterManager.delegates.append(self)

        // Disable editing mode so that printers cannot be reordered
        tableView.isEditing = false
        reloadPrinters()
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)

        // Stop listening to events when printers get updated from iCloud information
        cloudKitPrinterManager.remove(cloudKitPrinterDelegate: self)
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
        return printers.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "printerCell", for: indexPath)

        cell.textLabel?.text = printers[indexPath.row].name
        cell.detailTextLabel?.text = printers[indexPath.row].hostname

        return cell
    }
    
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        ThemeUIUtils.themeCell(cell: cell)
    }

    // Delete is only available if app is not in read-only mode
    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        return !appConfiguration.appLocked()
    }
    
    // Override to support editing the table view.
    func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        if editingStyle == .delete {
            let printerToDelete = printers[indexPath.row]
            // Update other devices via CloudKit
            self.cloudKitPrinterManager.pushDeletedPrinter(printer: printerToDelete)  // Properties are gone once deleted from Core Data so run this now
            
            // Delete Siri suggestions (user will need to manually delete recorded Shortcuts)
            IntentsDonations.deletePrinterIntents(printer: printerToDelete)

            // Delete the row from the data source
            printerManager.deletePrinter(printerToDelete, context: printerManager.managedObjectContext)
            printers = printerManager.getPrinters()

            // Push changes to Apple Watch
            self.watchSessionManager.pushPrinters()

            // Refresh UI table
            tableView.reloadData()
            updatePrinterControls()
        }
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        self.performSegue(withIdentifier: "gotoPrinterDetails", sender: self)
    }
    
    func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
        return tableView.isEditing ? .none : .delete
    }
    
    func tableView(_ tableView: UITableView, shouldIndentWhileEditingRowAt indexPath: IndexPath) -> Bool {
        return false
    }
    
    func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        return !appConfiguration.appLocked()
    }
    
    func tableView(_ tableView: UITableView, moveRowAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath) {
        // Reorder array of printers
        let toMove = printers.remove(at: sourceIndexPath.row)
        printers.insert(toMove, at: destinationIndexPath.row)
        // Store new ordered printers
        NSLog("Storing new printers order")
        let modified = Date()
        for (index, printer) in printers.enumerated() {
            let newObjectContext = printerManager.safePrivateContext()
            let printerToUpdate = newObjectContext.object(with: printer.objectID) as! Printer
            guard printerToUpdate.position != Int16(index) else { continue }
            // Update printer position
            printerToUpdate.position = Int16(index)
            printerToUpdate.userModified = modified
            // Mark that printer needs to be updated in iCloud (we now track position so we need to update this data in iCloud)
            printerToUpdate.iCloudUpdate = true
            // Persist updated printer
            printerManager.updatePrinter(printerToUpdate, context: newObjectContext)
            // Update other devices via CloudKit
        }
        // Push changes to iCloud so other devices of the user get updated (only if iCloud enabled and user is logged in)
        self.cloudKitPrinterManager.pushChanges(completion: nil)
        // Push changes to Apple Watch
        self.watchSessionManager.pushPrinters()
    }

    // MARK: - Buttons

    @objc private func reorderClicked(_ sender: Any) {
        // Enable or disable editing mode so that printers can be reordered
        tableView.isEditing = !tableView.isEditing
        tableView.reloadData()
        updatePrinterControls()
    }

    @IBAction private func addPrinterClicked(_ sender: Any) {
        performSegue(withIdentifier: "selectConnectivityType", sender: sender)
    }

    private func reloadPrinters() {
        printers = printerManager.getPrinters()
        tableView.reloadData()
        updatePrinterControls()
    }

    private func updatePrinterControls() {
        let locked = appConfiguration.appLocked()
        let canReorder = !locked && printers.count > 1
        if !canReorder {
            tableView.isEditing = false
        }
        var actions = [locked ? lockedAddButton! : addPrinterButton!]
        if canReorder {
            actions.append(tableView.isEditing ? doneReorderingButton : reorderButton)
        }
        navigationItem.rightBarButtonItems = actions
        if let bar = navigationController?.navigationBar {
            ThemeUIUtils.styleNavigationButtons(on: bar, tint: bar.tintColor)
        }
        tableView.backgroundView = printers.isEmpty ? emptyPrinterList(locked: locked) : nil
    }

    private func emptyPrinterList(locked: Bool) -> UIView {
        let background = UIView()
        background.backgroundColor = currentTheme.backgroundColor()

        let title = UILabel()
        title.text = NSLocalizedString("No Printers", comment: "")
        title.textColor = currentTheme.primaryContentColor()
        title.font = .preferredFont(forTextStyle: .title2)
        title.adjustsFontForContentSizeCategory = true
        title.textAlignment = .center
        title.numberOfLines = 0
        title.accessibilityTraits.insert(.header)

        let stack = UIStackView(arrangedSubviews: [title])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        if !locked {
            var configuration = UIButton.Configuration.tinted()
            configuration.title = NSLocalizedString("Add Printer", comment: "")
            configuration.image = UIImage(systemName: "plus")
            configuration.imagePadding = 8
            configuration.baseForegroundColor = currentTheme.primaryContentColor()
            configuration.baseBackgroundColor = currentTheme.tintColor()
            let button = UIButton(configuration: configuration)
            button.addTarget(self, action: #selector(addPrinterClicked(_:)), for: .primaryActionTriggered)
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            stack.addArrangedSubview(button)
        }

        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: background.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: background.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: background.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: background.trailingAnchor, constant: -20)
        ])
        return background
    }
    
    // MARK: - Navigation

    // In a storyboard-based application, you will often want to do a little preparation before navigation
    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        // Get the new view controller using segue.destinationViewController.
        // Pass the selected object to the new view controller.
        
        if segue.identifier == "gotoPrinterDetails" {
            if let printerDetailsController = segue.destination as? PrinterDetailsViewController {
                let selectedPrinter: Printer = printers[(tableView.indexPathForSelectedRow?.row)!]
                printerDetailsController.updatePrinter = selectedPrinter
            }
        } else if segue.identifier == "addNewPrinterGlobalAPI" {
            if let printerDetailsController = segue.destination as? PrinterDetailsViewController {
                printerDetailsController.newPrinterPosition = Int16(printers.count)
            }
        } else if segue.identifier == "addNewPrinterAppKey" {
            if let appKeyProbeViewController = segue.destination as? AppKeyViewController {
                appKeyProbeViewController.newPrinterPosition = Int16(printers.count)
            }
        } else if segue.identifier == "addNewPrinterOctoEverywhere" {
            if let printerDetailsController = segue.destination as? AddOctoEverywherePrinterViewController {
                printerDetailsController.newPrinterPosition = Int16(printers.count)
            }
        } else if segue.identifier == "addNewPrinterTSD" {
            if let printerDetailsController = segue.destination as? AddTSDPrinterViewController {
                printerDetailsController.newPrinterPosition = Int16(printers.count)
            }
        } else if segue.identifier == "selectConnectivityType",
                  let picker = segue.destination as? PrinterConnectionTypeViewController,
                  let popover = picker.popoverPresentationController {
            popover.delegate = self
            if let button = sender as? UIButton {
                popover.barButtonItem = nil
                popover.sourceView = button
                popover.sourceRect = button.bounds
            }
            picker.prepareToPresent(from: self)
        }
    }
    
    // MARK: - Unwind operations

    @IBAction func unwindPrintersUpdated(_ sender: UIStoryboardSegue) {
        reloadPrinters()
    }
    
    @IBAction func addNewPrinterGlobalAPI(_ sender: UIStoryboardSegue) {
        DispatchQueue.main.async {
            self.performSegue(withIdentifier: "addNewPrinterGlobalAPI", sender: self)
        }
    }
    
    @IBAction func addNewPrinterAppKey(_ sender: UIStoryboardSegue) {
        DispatchQueue.main.async {
            self.performSegue(withIdentifier: "addNewPrinterAppKey", sender: self)
        }
    }
    
    @IBAction func addNewPrinterOctoEverywhere(_ sender: UIStoryboardSegue) {
        DispatchQueue.main.async {
            self.performSegue(withIdentifier: "addNewPrinterOctoEverywhere", sender: self)
        }
    }
    
    @IBAction func addNewPrinterTSD(_ sender: UIStoryboardSegue) {
        DispatchQueue.main.async {
            self.performSegue(withIdentifier: "addNewPrinterTSD", sender: self)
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
    
    // MARK: - CloudKitPrinterDelegate
    
    func printersUpdated() {
        DispatchQueue.main.async {
            self.reloadPrinters()
        }
    }    
}
