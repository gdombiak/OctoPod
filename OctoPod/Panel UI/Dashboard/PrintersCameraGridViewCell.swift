import UIKit

class PrintersCameraGridViewCell: UICollectionViewCell {
    
    @IBOutlet weak var cameraPlaceholderView: UIView!
    @IBOutlet weak var cameraPlaceholderViewWidthAnchor: NSLayoutConstraint!
    @IBOutlet weak var cameraPlaceholderViewHeightAnchor: NSLayoutConstraint!
    @IBOutlet weak var filenameLabel: UILabel!
    @IBOutlet weak var progressLabel: UILabel!
    @IBOutlet weak var etaLabel: UILabel!
    @IBOutlet weak var progressImageView: UIImageView!
    @IBOutlet weak var etaImageView: UIImageView!
    @IBOutlet weak var expandButton: UIButton!

    override func awakeFromNib() {
        super.awakeFromNib()
        let metricSymbol = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        progressImageView?.image = UIImage(systemName: "chart.pie", withConfiguration: metricSymbol)
        progressImageView?.contentMode = .center
        etaImageView?.image = UIImage(systemName: "clock", withConfiguration: metricSymbol)
        etaImageView?.contentMode = .center

        let expandSymbol = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        expandButton?.setImage(UIImage(systemName: "arrow.up.left.and.arrow.down.right", withConfiguration: expandSymbol), for: .normal)
        expandButton?.contentHorizontalAlignment = .center
        expandButton?.contentVerticalAlignment = .center
        expandButton?.tintColor = .white
        expandButton?.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        expandButton?.layer.cornerRadius = 12
        expandButton?.clipsToBounds = true
        expandButton?.accessibilityLabel = NSLocalizedString("Full screen camera", comment: "VoiceOver label for expanding camera to full screen")
    }

    func applyTheme(_ theme: Theme.ThemeChoice) {
        let iconTint = theme.secondaryContentColor()
        progressImageView?.tintColor = iconTint
        etaImageView?.tintColor = iconTint
    }
    
    weak var delegate: PrintersCameraGridViewCellDelegate?
    
    /// Private variable to handle adding and removing from super view
    private weak var _hostedView: UIView? {
        didSet {
            if let oldValue = oldValue {
                if oldValue.isDescendant(of: self) { //Make sure that hostedView hasn't been added as a subview to a different cell
                    oldValue.removeFromSuperview()
                }
            }

            if let _hostedView = _hostedView {
                _hostedView.frame = cameraPlaceholderView.bounds
                _hostedView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                cameraPlaceholderView.addSubview(_hostedView)                
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let hosted = _hostedView, hosted.superview === cameraPlaceholderView {
            hosted.frame = cameraPlaceholderView.bounds
        }
    }

    /// Public lazy variable that properly handles hosted views
    weak var hostedView: UIView? {
        get {
            /// Only return hosted view if the cell has not been reused. This means
            /// that hosted view is stil part of this cell
            guard _hostedView?.isDescendant(of: self) ?? false else {
                _hostedView = nil
                return nil
            }

            return _hostedView
        }
        set {
            _hostedView = newValue
        }
    }

    @IBAction func expandButtonClicked(_ sender: Any) {
        delegate?.expandCameraClicked(cell: self)
    }
    
    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        layoutAttributes.bounds.size.height = systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height
        return layoutAttributes
    }
}
