import UIKit

class OctorelayViewCell: UITableViewCell {
    
    let appConfiguration: AppConfiguration = { return (UIApplication.shared.delegate as! AppDelegate).appConfiguration }()
    
    @IBOutlet weak var titleLabel: UILabel!
    @IBOutlet weak var powerButton: UIButton!

    var id: String!
    
    var isPowerOn: Bool? // nil if unknown

    var parentVC: OctorelayViewController!

    override func awakeFromNib() {
        super.awakeFromNib()
        // Initialization code
    }
    
    func setPowerState(isPowerOn: Bool?) {
        let symbol = UIImage.SymbolConfiguration(pointSize: 22, weight: .medium)
        if let on = isPowerOn {
            // Enable power button
            powerButton.isEnabled = !appConfiguration.appLocked() // Enable button only if app is not locked
            powerButton.setImage(UIImage(systemName: on ? "power.circle.fill" : "power.circle", withConfiguration: symbol), for: .normal)
            powerButton.tintColor = on ? .systemGreen : Theme.currentTheme().secondaryContentColor()
        } else {
            // Disable power button since state is undefined
            powerButton.isEnabled = false
            // Assume power is off so render this image
            powerButton.setImage(UIImage(systemName: "power.circle", withConfiguration: symbol), for: .normal)
            powerButton.tintColor = Theme.currentTheme().secondaryContentColor()
        }
        self.isPowerOn = isPowerOn
    }
    
    @IBAction func powerPressed(_ sender: AnyObject) {
        parentVC.toggleRelay(objectId: id)
    }
}
