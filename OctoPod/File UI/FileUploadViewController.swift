import UIKit
import UniformTypeIdentifiers

protocol FileUploadHosting: AnyObject {
    func uploadBelongsToSelectedPrinter(_ controller: FileUploadViewController) -> Bool
    func handleFinishedFileUpload(_ controller: FileUploadViewController)
    func showFileUploadFailure(_ controller: FileUploadViewController, message: String)
}

final class FileUploadViewController: PanelGuidanceViewController {

    private lazy var printerManager = (UIApplication.shared.delegate as! AppDelegate).printerManager
    lazy var octoprintClient = (UIApplication.shared.delegate as! AppDelegate).octoprintClient
    private lazy var cloudFilesManager = (UIApplication.shared.delegate as! AppDelegate).cloudFilesManager

    private(set) var currentFolder: PrintFile?
    private(set) var selectedLocation: CloudFilesManager.Location?
    private(set) var uploaded = false
    private(set) var uploadPrinterIdentity: FilesTreeViewController.PrinterIdentity?
    private weak var uploadHost: FileUploadHosting?
    private weak var fallbackUploadHost: FileUploadHosting?

    let octoPrintButton = UIButton(type: .system)
    let sdCardButton = UIButton(type: .system)
    private var isUploading = false {
        didSet {
            isModalInPresentation = isUploading
            updateButtons()
        }
    }

    override var surfaceColor: UIColor { theme.backgroundColor() }

    func prepareToPresent(from presenter: UIViewController, in folder: PrintFile?,
                          fallbackHost: FileUploadHosting? = nil,
                          printerIdentity: FilesTreeViewController.PrinterIdentity?) {
        uploadHost = presenter as? FileUploadHosting
        fallbackUploadHost = fallbackHost
        currentFolder = folder
        uploadPrinterIdentity = printerIdentity
        if #available(iOS 26.0, *),
           let bar = presenter.navigationController?.navigationBar,
           let popover = popoverPresentationController {
            popover.sourceItem = nil
            popover.sourceView = bar
            popover.sourceRect = Self.anchorRect(in: bar)
            popover.permittedArrowDirections = .up
        }
        prepareToPresent(from: presenter)
    }

    static func anchorRect(in bar: UINavigationBar) -> CGRect {
        bar.layoutIfNeeded()
        let layoutFrame = bar.safeAreaLayoutGuide.layoutFrame
        let safeFrame = layoutFrame.width > 1 ? layoutFrame : bar.bounds
        let offset = min(36, safeFrame.width / 2)
        let x = bar.effectiveUserInterfaceLayoutDirection == .rightToLeft
            ? safeFrame.minX + offset : safeFrame.maxX - offset
        return CGRect(x: x, y: bar.bounds.maxY - 1, width: 1, height: 1)
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        let heading = makeLabel(NSLocalizedString("Upload File", comment: "Upload destination popover title"), style: .headline)
        heading.accessibilityTraits.insert(.header)
        let header = UIStackView(arrangedSubviews: [iconBadge("square.and.arrow.up"), heading])
        header.alignment = .center
        header.spacing = 10
        content.addArrangedSubview(header)

        for button in [octoPrintButton, sdCardButton] {
            button.contentHorizontalAlignment = .leading
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            content.addArrangedSubview(button)
        }
        octoPrintButton.addAction(UIAction { [weak self] _ in self?.chooseLocation(.OctoPrint) }, for: .touchUpInside)
        sdCardButton.addAction(UIAction { [weak self] _ in self?.chooseLocation(.SDCard) }, for: .touchUpInside)
        configureButtons()
        updateButtons()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        uploaded = false
        updateButtons()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded, previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            configureButtons()
            updateButtons()
        }
    }

    private func configureButtons() {
        configureActionButton(octoPrintButton, title: NSLocalizedString("Upload to OctoPrint", comment: ""),
                              image: UIImage(systemName: "folder"))
        configureActionButton(sdCardButton, title: NSLocalizedString("Upload to SD Card (root)", comment: ""),
                              image: UIImage(systemName: "sdcard"))
    }

    private func updateButtons() {
        octoPrintButton.isEnabled = !isUploading
        let supportsSD = printerManager?.getDefaultPrinter()?.sdSupport == true
        let state = octoprintClient.lastKnownState
        sdCardButton.isEnabled = !isUploading && supportsSD && state?.printing != true && state?.closedOrError == false
        octoPrintButton.configuration?.showsActivityIndicator = isUploading && selectedLocation == .OctoPrint
        sdCardButton.configuration?.showsActivityIndicator = isUploading && selectedLocation == .SDCard
    }

    private func chooseLocation(_ location: CloudFilesManager.Location) {
        guard cloudFilesManager.containerUrl != nil else {
            showAlert(NSLocalizedString("Warning", comment: ""), message: NSLocalizedString("Enable iCloud under iOS Settings to use this feature", comment: ""), done: nil)
            return
        }
        presentDocumentPicker(for: location)
    }

    func presentDocumentPicker(for location: CloudFilesManager.Location) {
        let picker = UploadDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: false)
        picker.delegate = picker
        picker.modalPresentationStyle = .fullScreen
        picker.onFilePicked = { [weak self] url in
            self?.uploadFile(at: url, to: location)
        }
        present(picker, animated: false)
    }
    
    // MARK: - Private functions
    
    func uploadFile(at url: URL, to location: CloudFilesManager.Location) {
        guard !isUploading else { return }
        guard let printerID = uploadPrinterIdentity?.printerID,
              (uploadHost ?? fallbackUploadHost)?.uploadBelongsToSelectedPrinter(self) == true else {
            finishUploadPresentation {}
            return
        }
        if location == .OctoPrint, currentFolder != nil, currentFolder?.path == nil {
            finishFailedUpload(message: NSLocalizedString("Location no longer valid. Refresh files", comment: ""))
            return
        }
        let isSecured = url.startAccessingSecurityScopedResource() == true
        let fileData = try? Data(contentsOf: url)
        if isSecured {
            url.stopAccessingSecurityScopedResource()
        }
        guard let fileData else {
            showAlert(NSLocalizedString("Warning", comment: ""), message: NSLocalizedString("Failed to read file from iCloud", comment: ""), done: nil)
            return
        }
        
        selectedLocation = location
        isUploading = true
        let callback = { (uploaded: Bool, error: Error?, response: HTTPURLResponse) in
            DispatchQueue.main.async {
                self.isUploading = false
                self.uploaded = uploaded
                if uploaded {
                    self.finishSuccessfulUpload()
                    return
                }

                let message: String
                switch response.statusCode {
                case 400:
                    message = NSLocalizedString("Invalid file type", comment: "")
                case 404:
                    message = NSLocalizedString("Location no longer valid. Refresh files", comment: "")
                case 409:
                    message = NSLocalizedString("Cannot replace file that is being printed or printer is busy", comment: "")
                default:
                    message = error?.localizedDescription ?? NSLocalizedString("Failed to upload file", comment: "")
                }
                self.finishFailedUpload(message: message)
            }
        }

        switch location {
        case .OctoPrint:
            octoprintClient.uploadFileToOctoPrint(path: currentFolder?.path, filename: url.lastPathComponent,
                                                 fileContent: fileData, toPrinter: printerID, callback: callback)
        case .SDCard:
            octoprintClient.uploadFileToSDCard(filename: url.lastPathComponent,
                                               fileContent: fileData, toPrinter: printerID, callback: callback)
        }
    }

    fileprivate func showAlert(_ title: String, message: String, done: (() -> Void)?) {
        UIUtils.showAlert(presenter: self, title: title, message: message, done: done)
    }

    private func finishSuccessfulUpload() {
        finishUploadPresentation {
            (self.uploadHost ?? self.fallbackUploadHost)?.handleFinishedFileUpload(self)
        }
    }

    private func finishFailedUpload(message: String) {
        finishUploadPresentation {
            (self.uploadHost ?? self.fallbackUploadHost)?.showFileUploadFailure(self, message: message)
        }
    }

    private func finishUploadPresentation(completion: @escaping () -> Void) {
        if isBeingDismissed {
            if let coordinator = transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { _ in
                    completion()
                }
            } else {
                DispatchQueue.main.async(execute: completion)
            }
            return
        }
        if let presenter = presentingViewController {
            presenter.dismiss(animated: false, completion: completion)
            return
        }
        completion()
    }

}

private final class UploadDocumentPickerViewController: UIDocumentPickerViewController, UIDocumentPickerDelegate {

    var onFilePicked: ((URL) -> Void)?
    private var pickedURL: URL?

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        pickedURL = urls.first
        deliverSelectionAfterDismissal()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        deliverSelectionAfterDismissal()
    }

    private func deliverSelectionAfterDismissal() {
        // A provider can report the selection while UIKit is still dismissing the picker.
        DispatchQueue.main.async {
            guard self.presentingViewController == nil, let url = self.pickedURL else { return }
            self.pickedURL = nil
            self.onFilePicked?(url)
            self.onFilePicked = nil
        }
    }
}
