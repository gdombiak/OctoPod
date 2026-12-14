import UIKit

final class SelectDefaultPrinterViewController: PanelGuidanceViewController {

    weak var panelViewController: PanelViewController?

    @IBOutlet private weak var dashboardButton: UIButton!

    override var maximumWidth: CGFloat { 320 }
    override var footer: UIView? { dashboardButton }

    override func maximumHeight(in availableSize: CGSize) -> CGFloat {
        let defaultLimit = super.maximumHeight(in: availableSize)
        guard let panelView = panelViewController?.viewIfLoaded else {
            return defaultLimit
        }
        // Keep the popover below the navigation bar while using the full available height
        // in compact landscape so short lists (e.g. 2 printers + Dashboard) fit without scrolling.
        let arrowAndMargin: CGFloat = 28
        if let window = panelView.window,
           let bar = panelViewController?.navigationController?.navigationBar {
            let barBottom = bar.convert(bar.bounds, to: window).maxY
            let windowSafeBottom = window.safeAreaLayoutGuide.layoutFrame.maxY
            let belowBarToWindow = max(1, windowSafeBottom - barBottom - arrowAndMargin)
            let isLandscape = availableSize.width > availableSize.height
            if isLandscape {
                return min(defaultLimit, belowBarToWindow)
            }
            let safeHeight = panelView.safeAreaLayoutGuide.layoutFrame.height
            let belowBarToTabBar = safeHeight > 1 ? max(1, safeHeight - arrowAndMargin) : belowBarToWindow
            return min(defaultLimit, belowBarToTabBar)
        }
        let safeHeight = panelView.safeAreaLayoutGuide.layoutFrame.height
        let belowNavigationBar = safeHeight > 1 ? max(1, safeHeight - arrowAndMargin) : defaultLimit
        return min(defaultLimit, belowNavigationBar)
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        let title = makeLabel(panelViewController?.printerSelectButton?.title, style: .headline)
        title.accessibilityTraits.insert(.header)
        let header = UIStackView(arrangedSubviews: [iconBadge("printer"), title])
        header.alignment = .center
        header.spacing = 10
        content.addArrangedSubview(header)

        if let panelViewController {
            for printer in panelViewController.printerManager.getPrinters() {
                content.addArrangedSubview(makePrinterRow(for: printer))
            }
        }

        var configuration = UIButton.Configuration.tinted()
        configuration.title = dashboardButton.title(for: .normal)
        configuration.image = UIImage(systemName: "rectangle.grid.2x2")
        configuration.imagePadding = 8
        configuration.baseForegroundColor = theme.primaryContentColor()
        configuration.baseBackgroundColor = theme.tintColor()
        configuration.cornerStyle = .large
        configuration.titleLineBreakMode = .byWordWrapping
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { [weak self] attributes in
            var attributes = attributes
            attributes.font = UIFont.preferredFont(forTextStyle: .headline, compatibleWith: self?.traitCollection)
            return attributes
        }
        dashboardButton.configuration = configuration
        dashboardButton.titleLabel?.adjustsFontForContentSizeCategory = true
    }

    private func makePrinterRow(for printer: Printer) -> UIButton {
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = printer.defaultPrinter ? theme.tintColor().withAlphaComponent(0.13) : theme.backgroundColor()
        configuration.cornerStyle = .fixed
        configuration.background.cornerRadius = 12
        configuration.contentInsets = .zero
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            self?.selectPrinter(printer)
        })
        button.accessibilityLabel = printer.name
        button.accessibilityValue = printer.hostname

        let name = makeLabel(printer.name, style: .body)
        let address = makeLabel(printer.hostname, style: .subheadline)
        address.textColor = theme.primaryContentColor().withAlphaComponent(0.78)
        address.numberOfLines = 1
        address.lineBreakMode = .byTruncatingMiddle
        let labels = UIStackView(arrangedSubviews: [name, address])
        labels.axis = .vertical
        labels.spacing = 2

        let row = UIStackView(arrangedSubviews: [labels])
        row.alignment = .center
        row.spacing = 8
        if printer.defaultPrinter {
            button.accessibilityTraits.insert(.selected)
            let checkmark = UIImageView(image: UIImage(systemName: "checkmark",
                withConfiguration: UIImage.SymbolConfiguration(textStyle: .body, scale: .medium)))
            checkmark.tintColor = theme.tintColor()
            checkmark.adjustsImageSizeForAccessibilityContentSizeCategory = true
            checkmark.setContentHuggingPriority(.required, for: .horizontal)
            checkmark.setContentCompressionResistancePriority(.required, for: .horizontal)
            row.addArrangedSubview(checkmark)
        }

        row.isUserInteractionEnabled = false
        row.accessibilityElementsHidden = true
        row.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(row)
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            row.topAnchor.constraint(equalTo: button.topAnchor, constant: 10),
            row.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -10),
            row.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -12)
        ])
        return button
    }

    private func selectPrinter(_ printer: Printer) {
        panelViewController?.changeDefaultPrinter(printer: printer)
        dismiss(animated: true)
    }

    @IBAction func openPrintersDashboard(_ sender: Any) {
        dismiss(animated: true) {
            self.panelViewController?.performSegue(withIdentifier: "printers_dashboard", sender: nil)
        }
    }
}
