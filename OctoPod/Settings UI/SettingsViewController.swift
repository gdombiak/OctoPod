import UIKit

final class SettingsTabViewController: UIViewController {
    @IBOutlet private weak var tableContainer: UIView!
    private var tabBarConstraint: NSLayoutConstraint?

    override func viewDidLoad() {
        super.viewDidLoad()
        if let settings = children.first as? SettingsViewController {
            setContentScrollView(settings.tableView, for: .all)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        view.backgroundColor = Theme.currentTheme().backgroundColor()
    }

    func scrollToTop() {
        guard let table = contentScrollView(for: .top) else { return }
        let top = -table.adjustedContentInset.top
        guard table.contentOffset.y > top else { return }
        table.setContentOffset(CGPoint(x: table.contentOffset.x, y: top), animated: true)
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        if #available(iOS 26.0, *), let tabs = tabBarController,
           tabBarConstraint?.isActive != true, view.isDescendant(of: tabs.view) {
            let constraint = tableContainer.bottomAnchor.constraint(
                lessThanOrEqualTo: tabs.contentLayoutGuide.bottomAnchor, constant: -5)
            constraint.isActive = true
            tabBarConstraint = constraint
        }
    }
}

class SettingsViewController: DynamicTypeStaticUITableViewController {

    override func showsCardBackground(at indexPath: IndexPath) -> Bool {
        allowsDynamicTypeRow(at: indexPath)
    }

    override func allowsDynamicTypeRow(at indexPath: IndexPath) -> Bool {
        // The Apple Watch row is removed on iPad by a zero height, not by deleting the cell.
        if indexPath.row == 4 && UIDevice.current.userInterfaceIdiom == .pad {
            return false
        }
        return true
    }

    @IBOutlet weak var printersLabel: UILabel!
    @IBOutlet weak var appearanceLabel: UILabel!
    @IBOutlet weak var securityLabel: UILabel!
    @IBOutlet weak var dialogsLabel: UILabel!
    @IBOutlet weak var appleWatchLabel: UILabel!
    @IBOutlet weak var devicesLabel: UILabel!
    @IBOutlet weak var siriLabel: UILabel!
    @IBOutlet weak var supportLabel: UILabel!
    @IBOutlet weak var sponsorLabel: UILabel!

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let theme = Theme.currentTheme()
        let glyph = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        let rows: [(UILabel, String)] = [
            (printersLabel, "printer"), (appearanceLabel, "circle.lefthalf.filled"),
            (securityLabel, "lock.shield"), (dialogsLabel, "text.bubble"),
            (appleWatchLabel, "applewatch"), (devicesLabel, "icloud"),
            (siriLabel, "waveform"), (supportLabel, "lifepreserver"), (sponsorLabel, "heart")
        ]
        for (label, symbol) in rows {
            label.textColor = theme.primaryContentColor()
            // Each menu row has one existing icon beside its label.
            if let icon = label.superview?.subviews.first(where: { $0 is UIImageView }) as? UIImageView,
               let image = UIImage(systemName: symbol, withConfiguration: glyph) {
                icon.contentMode = .center
                icon.image = image
                icon.tintColor = theme.tintColor()
                icon.backgroundColor = theme.tintColor().withAlphaComponent(0.13)
                icon.layer.cornerRadius = 8
                icon.layer.cornerCurve = .continuous
            }
        }
    }
    
    override func tableView(_ tableView: UITableView, willDisplayFooterView view: UIView, forSection section: Int) {
        super.tableView(tableView, willDisplayFooterView: view, forSection: section)
        let footer: UITableViewHeaderFooterView = view as! UITableViewHeaderFooterView
        footer.textLabel?.textAlignment = .center
    }
    
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        let dictionary = Bundle.main.infoDictionary!
        let version = dictionary["CFBundleShortVersionString"] as! String
        let build = dictionary["CFBundleVersion"] as! String
        return "OctoPod v\(version) build \(build)"
    }
    
    override func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        if indexPath.row == 4 && UIDevice.current.userInterfaceIdiom == .pad {
            // Hide Apple Watch settings when on the iPad
            return 0
        }
        return super.tableView(tableView, heightForRowAt: indexPath)
    }

    override func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
        if indexPath.row == 4 && UIDevice.current.userInterfaceIdiom == .pad {
            return 0
        }
        return 60
    }
}
