import UIKit
import CoreData

class PluginUpdatesViewController: UIViewController, UITableViewDataSource {
    
    lazy var printerManager: PrinterManager = (UIApplication.shared.delegate as! AppDelegate).printerManager!
    lazy var pluginUpdatesManager: PluginUpdatesManager = (UIApplication.shared.delegate as! AppDelegate).pluginUpdatesManager

    var availableUpdates: Array<PluginUpdatesManager.UpdateAvailable>?
    var printerID: NSManagedObjectID?

    @IBOutlet weak var tableView: UITableView!

    override func viewDidLoad() {
        super.viewDidLoad()
    }

    // MARK: - Table view data source

    func numberOfSections(in tableView: UITableView) -> Int {
        return 1
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return availableUpdates?.count ?? 0
    }
    
    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return NSLocalizedString("Update Available", comment: "Title for window that alerts user that updates for plugins are available")
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "updateAvailable", for: indexPath)

        // Configure the cell...
        cell.textLabel?.text = availableUpdates![indexPath.row].pluginName
        cell.detailTextLabel?.text = availableUpdates![indexPath.row].version

        return cell
    }
    
    @IBAction func dismissClicked(_ sender: Any) {
        // Close window
        self.dismiss(animated: true, completion: nil)
    }
    
    @IBAction func ignoreClicked(_ sender: Any) {
        // Snooze alerts for this specific update and printer
        if let printerID, let updates = availableUpdates,
           let printer = try? printerManager.managedObjectContext.existingObject(with: printerID) as? Printer,
           !printer.isDeleted {
            pluginUpdatesManager.snoozeUpdatesFor(printer: printer, updatesAvailable: updates)
        }
        // Close window
        self.dismiss(animated: true, completion: nil)
    }
}
