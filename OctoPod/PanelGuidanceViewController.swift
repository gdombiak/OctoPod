import UIKit

class PanelGuidanceViewController: UIViewController {

    let content = UIStackView()
    let theme = Theme.currentTheme()
    var maximumWidth: CGFloat { 340 }
    var footer: UIView? { nil }
    var surfaceColor: UIColor { theme.cellBackgroundColor() }
    var minimumPinnedBodyHeight: CGFloat { 36 }

    func maximumHeight(in availableSize: CGSize) -> CGFloat {
        max(1, availableSize.height - 48)
    }

    let scrollView = UIScrollView()
    private let insets = NSDirectionalEdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)
    private let footerSpacing: CGFloat = 12
    private var pinnedFooterConstraints: [NSLayoutConstraint] = []
    private var scrollBottomConstraint: NSLayoutConstraint!
    private var editingViewportSize: CGSize?

    var guidanceContentWidth: CGFloat {
        view.safeAreaLayoutGuide.layoutFrame.width - insets.leading - insets.trailing
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        ThemeUIUtils.applyInterfaceStyle(to: self)
        view.backgroundColor = surfaceColor
        view.tintColor = theme.tintColor()

        content.axis = .vertical
        content.spacing = 10
        content.translatesAutoresizingMaskIntoConstraints = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(content)
        view.addSubview(scrollView)

        let safeArea = view.safeAreaLayoutGuide
        scrollBottomConstraint = scrollView.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -insets.bottom)
        let contentGuide = scrollView.contentLayoutGuide
        let frameGuide = scrollView.frameLayoutGuide
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: insets.leading),
            scrollView.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -insets.trailing),
            scrollView.topAnchor.constraint(equalTo: safeArea.topAnchor, constant: insets.top),
            content.leadingAnchor.constraint(equalTo: contentGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: contentGuide.trailingAnchor),
            content.topAnchor.constraint(equalTo: contentGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: contentGuide.bottomAnchor),
            content.widthAnchor.constraint(equalTo: frameGuide.widthAnchor)
        ])

        if let footer {
            footer.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(footer)
            pinnedFooterConstraints = [
                footer.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
                footer.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
                footer.topAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: footerSpacing),
                footer.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -insets.bottom)
            ]
            NSLayoutConstraint.activate(pinnedFooterConstraints)
            footer.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        } else {
            scrollBottomConstraint.isActive = true
        }
    }

    func setFooterScrollsWithContent(_ scrolls: Bool) {
        guard let footer, (footer.superview === content) != scrolls else { return }
        if scrolls {
            NSLayoutConstraint.deactivate(pinnedFooterConstraints)
            content.addArrangedSubview(footer)
            scrollBottomConstraint.isActive = true
        } else {
            scrollBottomConstraint.isActive = false
            footer.removeFromSuperview()
            view.addSubview(footer)
            NSLayoutConstraint.activate(pinnedFooterConstraints)
        }
    }

    func keepVisibleWhileEditing(_ field: UITextField, alongside action: UIView? = nil) {
        guard field.isFirstResponder else {
            editingViewportSize = nil
            return
        }
        guard editingViewportSize != scrollView.bounds.size else { return }
        editingViewportSize = scrollView.bounds.size
        scrollView.layoutIfNeeded()
        let fieldRect = field.convert(field.bounds, to: scrollView).insetBy(dx: 0, dy: -6)
        if let action, action.superview === content {
            let editingRect = fieldRect.union(action.convert(action.bounds, to: scrollView))
            if editingRect.height <= scrollView.bounds.height {
                scrollView.scrollRectToVisible(editingRect, animated: false)
                return
            }
        }
        scrollView.scrollRectToVisible(fieldRect, animated: false)
    }

    func prepareToPresent(from presenter: UIViewController) {
        loadViewIfNeeded()
        popoverPresentationController?.backgroundColor = surfaceColor
        updatePreferredSize(in: presenter.view.window?.safeAreaLayoutGuide.layoutFrame.size ?? presenter.view.bounds.size)
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let width = guidanceContentWidth
        guard footer != nil, width > 1 else { return }
        let fitting = CGSize(width: width, height: .greatestFiniteMagnitude)
        let pinnedHeight = footerHeight(fitting: fitting) + footerSpacing
            + insets.top + insets.bottom + minimumPinnedBodyHeight
        setFooterScrollsWithContent(view.safeAreaLayoutGuide.layoutFrame.height < pinnedHeight)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let window = view.window {
            updatePreferredSize(in: window.safeAreaLayoutGuide.layoutFrame.size, laidOutContentWidth: scrollView.bounds.width)
        }
    }

    private func updatePreferredSize(in availableSize: CGSize, laidOutContentWidth: CGFloat = 0) {
        let width = min(maximumWidth, max(1, availableSize.width - 32))
        let idealContentWidth = max(1, width - insets.leading - insets.trailing)
        let contentWidth = laidOutContentWidth > 1 ? min(idealContentWidth, laidOutContentWidth) : idealContentWidth
        let fittingSize = CGSize(width: contentWidth, height: UIView.layoutFittingCompressedSize.height)
        let contentHeight = content.systemLayoutSizeFitting(
            fittingSize, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        ).height
        let footerSpace = footer?.superview === view ? footerHeight(fitting: fittingSize) + footerSpacing : 0
        let height = ceil(contentHeight + insets.top + insets.bottom + footerSpace)
        let size = CGSize(width: width, height: min(height, maximumHeight(in: availableSize)))
        if preferredContentSize != size {
            preferredContentSize = size
        }
    }

    func footerHeight(fitting size: CGSize) -> CGFloat {
        max(44, footer?.sizeThatFits(size).height ?? 0)
    }

    func makeLabel(_ text: String?, style: UIFont.TextStyle) -> UILabel {
        let label = UILabel()
        label.text = text
        label.textColor = theme.primaryContentColor()
        label.font = UIFont.preferredFont(forTextStyle: style, compatibleWith: traitCollection)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        return label
    }

    func configureActionButton(_ button: UIButton, title: String, image: UIImage? = nil,
                               style: UIButton.Configuration = .tinted()) {
        var configuration = style
        configuration.title = title
        configuration.image = image
        configuration.imagePadding = 10
        configuration.baseForegroundColor = theme.primaryContentColor()
        configuration.baseBackgroundColor = theme.tintColor()
        configuration.cornerStyle = .large
        configuration.titleLineBreakMode = .byWordWrapping
        let font = UIFont.preferredFont(forTextStyle: .headline, compatibleWith: traitCollection)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = font
            return attributes
        }
        button.configuration = configuration
    }

    func makeChoiceButton(title: String, subtitle: String, image: UIImage? = nil,
                          subtitleFont: UIFont? = nil,
                          subtitleLineBreakMode: NSLineBreakMode = .byWordWrapping,
                          action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = theme.backgroundColor()
        configuration.cornerStyle = .fixed
        configuration.background.cornerRadius = 12
        configuration.contentInsets = .zero
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        button.accessibilityLabel = title
        button.accessibilityValue = subtitle

        let titleLabel = makeLabel(title, style: .body)
        let subtitleLabel = makeLabel(subtitle, style: .footnote)
        if let subtitleFont {
            subtitleLabel.font = subtitleFont
        }
        subtitleLabel.textColor = theme.primaryContentColor().withAlphaComponent(0.78)
        subtitleLabel.lineBreakMode = subtitleLineBreakMode
        let labels = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        labels.axis = .vertical
        labels.spacing = 2

        let row: UIStackView
        if let image {
            let icon = UIImageView(image: image)
            icon.contentMode = .scaleAspectFit
            icon.widthAnchor.constraint(equalToConstant: 28).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 28).isActive = true
            row = UIStackView(arrangedSubviews: [icon, labels])
            row.alignment = .center
            row.spacing = 10
        } else {
            row = labels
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

    func iconBadge(_ name: String) -> UIView {
        let badge = UIView()
        badge.backgroundColor = theme.tintColor().withAlphaComponent(0.13)
        badge.layer.cornerRadius = 10
        badge.layer.cornerCurve = .continuous
        badge.isAccessibilityElement = false

        let image = UIImageView(image: UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)))
        image.translatesAutoresizingMaskIntoConstraints = false
        image.tintColor = theme.tintColor()
        badge.addSubview(image)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 36),
            badge.heightAnchor.constraint(equalToConstant: 36),
            image.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            image.centerYAnchor.constraint(equalTo: badge.centerYAnchor)
        ])
        return badge
    }
}
