import UIKit

/// Discovers OctoPrint instances advertised by its Discovery plugin or server.
final class ScanInstallationsViewController: PanelGuidanceViewController, NetServiceBrowserDelegate, NetServiceDelegate {

    private let browser = NetServiceBrowser()
    private var services: [NetService] = []
    private var resolvedURLs: Set<String> = []
    private var statusTimer: Timer?
    private let activityIndicator = UIActivityIndicatorView(style: .medium)
    private lazy var statusLabel = makeLabel(nil, style: .subheadline)
    private lazy var statusRow = UIStackView(arrangedSubviews: [activityIndicator, statusLabel])
    private let results = UIStackView()
    private let cancelButton = UIButton(type: .system)

    private(set) var selectedOctoPrint: (name: String, hostname: String)?
    override var footer: UIView? { cancelButton }

    override func viewDidLoad() {
        super.viewDidLoad()
        browser.delegate = self

        let title = makeLabel(NSLocalizedString("Find OctoPrint", comment: "Local printer discovery popover title"), style: .headline)
        title.accessibilityTraits.insert(.header)
        let header = UIStackView(arrangedSubviews: [iconBadge("magnifyingglass"), title])
        header.alignment = .center
        header.spacing = 10
        content.addArrangedSubview(header)

        activityIndicator.color = theme.tintColor()
        activityIndicator.hidesWhenStopped = true
        activityIndicator.isAccessibilityElement = false
        activityIndicator.setContentHuggingPriority(.required, for: .horizontal)
        activityIndicator.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusLabel.textColor = theme.primaryContentColor().withAlphaComponent(0.78)
        statusRow.alignment = .center
        statusRow.spacing = 8
        content.addArrangedSubview(statusRow)

        results.axis = .vertical
        results.spacing = 8
        content.addArrangedSubview(results)
        results.isHidden = true

        cancelButton.addAction(UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        }, for: .touchUpInside)
        configureCancelButton()
        showSearching()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        selectedOctoPrint = nil
        resolvedURLs.removeAll()
        results.arrangedSubviews.forEach { $0.removeFromSuperview() }
        results.isHidden = true
        showSearching()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            self?.showEmptyStatus()
        }
        browser.searchForServices(ofType: "_octoprint._tcp", inDomain: "")
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        statusTimer?.invalidate()
        browser.stop()
        for service in services {
            service.delegate = nil
            service.stop()
        }
        services.removeAll()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded, previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            configureCancelButton()
        }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 5)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        statusTimer?.invalidate()
        showEmptyStatus()
    }

    func netServiceDidResolveAddress(_ service: NetService) {
        guard services.contains(where: { $0 === service }),
              let url = octoPrintURL(service: service),
              resolvedURLs.insert(url).inserted else { return }

        statusTimer?.invalidate()
        activityIndicator.stopAnimating()
        statusRow.isHidden = true
        results.addArrangedSubview(makeResult(name: service.name, url: url))
        results.isHidden = false
    }

    private func makeResult(name: String, url: String) -> UIButton {
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = theme.backgroundColor()
        configuration.cornerStyle = .fixed
        configuration.background.cornerRadius = 12
        configuration.contentInsets = .zero
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.selectedOctoPrint = (name, url)
            self.performSegue(withIdentifier: "backFromDiscoverOctoPrintInstances", sender: self)
        })
        button.accessibilityLabel = name
        button.accessibilityValue = url

        let nameLabel = makeLabel(name, style: .body)
        let addressLabel = makeLabel(url, style: .footnote)
        addressLabel.textColor = theme.primaryContentColor().withAlphaComponent(0.78)
        addressLabel.lineBreakMode = .byCharWrapping
        let labels = UIStackView(arrangedSubviews: [nameLabel, addressLabel])
        labels.axis = .vertical
        labels.spacing = 2
        labels.isUserInteractionEnabled = false
        labels.accessibilityElementsHidden = true
        labels.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(labels)
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            labels.topAnchor.constraint(equalTo: button.topAnchor, constant: 10),
            labels.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -10),
            labels.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 12),
            labels.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -12)
        ])
        return button
    }

    private func configureCancelButton() {
        configureActionButton(cancelButton, title: NSLocalizedString("Cancel", comment: ""))
        cancelButton.titleLabel?.adjustsFontForContentSizeCategory = true
    }

    private func showSearching() {
        statusLabel.text = NSLocalizedString("Searching your local network…", comment: "Printer discovery in progress")
        statusRow.isHidden = false
        activityIndicator.startAnimating()
    }

    private func showEmptyStatus() {
        guard resolvedURLs.isEmpty else { return }
        activityIndicator.stopAnimating()
        statusLabel.text = NSLocalizedString("No OctoPrint servers found. You can enter the address manually.", comment: "Printer discovery empty state")
    }

    /// Returns the full URL from the advertised address, port and optional OctoPrint path.
    private func octoPrintURL(service: NetService) -> String? {
        guard let addresses = service.addresses,
              let address = resolveIPv4(addresses: addresses),
              service.port > 0 else { return nil }

        var path = ""
        if let data = service.txtRecordData(),
           let pathData = NetService.dictionary(fromTXTRecord: data)["path"] {
            path = String(data: pathData, encoding: .utf8) ?? ""
            if path.hasSuffix("/") {
                path.removeLast()
            }
        }
        switch service.port {
        case 443: return "https://\(address)\(path)"
        case 80: return "http://\(address)\(path)"
        default: return "http://\(address):\(service.port)\(path)"
        }
    }

    private func resolveIPv4(addresses: [Data]) -> String? {
        for data in addresses where data.count >= MemoryLayout<sockaddr_in>.size {
            var address = sockaddr_in()
            _ = withUnsafeMutableBytes(of: &address) { data.copyBytes(to: $0) }
            if Int32(address.sin_family) == AF_INET,
               let ip = String(cString: inet_ntoa(address.sin_addr), encoding: .ascii) {
                return ip
            }
        }
        return nil
    }
}
