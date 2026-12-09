import UIKit

class PrinterConnectionTypeTableViewController: ThemedStaticUITableViewController {

    @IBOutlet weak var appKeyLabel: UILabel!
    @IBOutlet weak var appKeyDetailsLabel: UILabel!
    @IBOutlet weak var globalKeyLabel: UILabel!
    @IBOutlet weak var globalKeyDetailsLabel: UILabel!
    @IBOutlet weak var octoeverywhereLabel: UILabel!
    @IBOutlet weak var octoeverywhereDetailsLabel: UILabel!
    @IBOutlet weak var tsdLabel: UILabel!
    @IBOutlet weak var tsdDetailsLabel: UILabel!

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let theme = Theme.currentTheme()
        appKeyLabel.textColor = theme.primaryContentColor()
        appKeyDetailsLabel.textColor = theme.secondaryContentColor()
        globalKeyLabel.textColor = theme.primaryContentColor()
        globalKeyDetailsLabel.textColor = theme.secondaryContentColor()
        octoeverywhereLabel.textColor = theme.primaryContentColor()
        octoeverywhereDetailsLabel.textColor = theme.secondaryContentColor()
        tsdLabel.textColor = theme.primaryContentColor()
        tsdDetailsLabel.textColor = theme.secondaryContentColor()
    }
    
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if indexPath.row == 0 {
            performSegue(withIdentifier: "selectedAppKey", sender: self)
        } else if indexPath.row == 1 {
            performSegue(withIdentifier: "selectedOctoEverywhere", sender: self)
        } else if indexPath.row == 2 {
            performSegue(withIdentifier: "selectedTSD", sender: self)
        } else {
            performSegue(withIdentifier: "selectedGlobalAPI", sender: self)
        }
    }
}
