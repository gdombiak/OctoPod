import UIKit

class FileDetailsViewController: ThemedStaticUITableViewController, DefaultPrinterManagerDelegate {
    
    let appConfiguration: AppConfiguration = { return (UIApplication.shared.delegate as! AppDelegate).appConfiguration }()
    let octoprintClient: OctoPrintClient = { return (UIApplication.shared.delegate as! AppDelegate).octoprintClient }()

    private weak var filesTreeVC: FilesTreeViewController?
    private(set) var printFile: PrintFile?
    private(set) var fileTarget: FilesTreeViewController.FileTarget?
    private(set) var filePrinterIdentity: FilesTreeViewController.PrinterIdentity?
    private var returnToRootOnAppearance = false

    var fileBelongsToSelectedPrinter: Bool {
        filesTreeVC?.isCurrentPrinterIdentity(filePrinterIdentity) == true
    }

    func configure(file: PrintFile, in filesTree: FilesTreeViewController) {
        configure(file: file, in: filesTree, printerIdentity: filesTree.currentPrinterIdentity)
    }

    func configure(file: PrintFile, in filesTree: FilesTreeViewController,
                   printerIdentity: FilesTreeViewController.PrinterIdentity?) {
        filesTreeVC = filesTree
        printFile = file
        filePrinterIdentity = printerIdentity
        fileTarget = filesTree.fileTarget(for: file, printerIdentity: printerIdentity)
    }

    private var canActOnFile: Bool {
        guard let fileTarget else { return false }
        return filesTreeVC?.isCurrentFileTarget(fileTarget) == true && !appConfiguration.appLocked()
    }

    private var canPrintFile: Bool {
        printFile?.canBePrinted() == true && canActOnFile
    }

    private var canDeleteFile: Bool {
        printFile?.canBeDeleted() == true && canActOnFile
    }

    @IBOutlet weak var fileTextLabel: UILabel!
    @IBOutlet weak var sizeTextLabel: UILabel!
    @IBOutlet weak var originTextLabel: UILabel!
    @IBOutlet weak var printTimeTextLabel: UILabel!
    @IBOutlet weak var uploadedTextLabel: UILabel!
    @IBOutlet weak var printedTextLabel: UILabel!
    
    @IBOutlet weak var fileNameLabel: UILabel!
    @IBOutlet weak var sizeLabel: UILabel!
    @IBOutlet weak var originLabel: UILabel!
    @IBOutlet weak var estimatedPrintTimeLabel: UILabel!
    @IBOutlet weak var uploadedDateLabel: UILabel!
    @IBOutlet weak var printedDateLabel: UILabel!
    
    @IBOutlet weak var thumbnailImageView: UIImageView!
    
    @IBOutlet weak var printButton: UIButton!
    @IBOutlet weak var deleteButton: UIButton!

    override var showsSectionCards: Bool { true }

    override func showsCardBackground(at indexPath: IndexPath) -> Bool {
        // The last row holds the preview, so it sits beneath the metadata card.
        indexPath.row < tableView.numberOfRows(inSection: indexPath.section) - 1
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // Hide empty rows at the bottom of the table
        tableView.tableFooterView = UIView()
        thumbnailImageView.layer.cornerRadius = 12
        thumbnailImageView.layer.cornerCurve = .continuous
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard fileBelongsToSelectedPrinter else {
            returnToRootOnAppearance = true
            printButton.isEnabled = false
            deleteButton.isEnabled = false
            thumbnailImageView.image = nil
            return
        }
        returnToRootOnAppearance = false
        fileNameLabel.text = printFile?.display
        sizeLabel.text = printFile?.displaySize()
        originLabel.text = printFile?.displayOrigin()
        estimatedPrintTimeLabel.text = UIUtils.secondsToEstimatedPrintTime(seconds: printFile?.estimatedPrintTime)
        uploadedDateLabel.text = UIUtils.dateToString(date: printFile?.date)
        printedDateLabel.text = UIUtils.dateToString(date: printFile?.lastPrintDate)
        
        printButton.isEnabled = canPrintFile
        deleteButton.isEnabled = canDeleteFile
        
        if let thumbnail = printFile?.thumbnail, let expectedIdentity = filePrinterIdentity {
            let client = filesTreeVC?.octoprintClient ?? octoprintClient
            client.getThumbnailImage(thumbnail) { [weak self] (data: Data?, error: Error?, response: HTTPURLResponse) in
                let image = data.flatMap(UIImage.init(data:))
                DispatchQueue.main.async {
                    guard let self, self.filePrinterIdentity == expectedIdentity, self.fileBelongsToSelectedPrinter else { return }
                    self.thumbnailImageView.image = image
                }
            }
        } else {
            thumbnailImageView.image = nil
        }

        filesTreeVC?.defaultPrinterManager.delegates.append(self)
        
        themeLabels()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard returnToRootOnAppearance else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.navigationController?.topViewController === self,
                  self.viewIfLoaded?.window != nil else { return }
            self.returnToRootOnAppearance = false
            self.returnToRootFolderIfNeeded()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        filesTreeVC?.defaultPrinterManager.remove(defaultPrinterManagerDelegate: self)
    }

    // MARK: - DefaultPrinterManagerDelegate

    func defaultPrinterChanged() {
        DispatchQueue.main.async { [weak self] in
            self?.returnToRootFolderIfNeeded()
        }
    }
    
    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        // Dispose of any resources that can be recreated.
    }
    
    // MARK: - Button operations

    @IBAction func printClicked(_ sender: Any) {
        guard canPrintFile else { return }
        if appConfiguration.confirmationStartPrint() {
            showConfirm(message: NSLocalizedString("Do you want to print this file?", comment: "")) { (UIAlertAction) in
                guard self.canPrintFile else { return }
                self.performSegue(withIdentifier: "backFromPrint", sender: self)
            } no: { (UIAlertAction) in
                // Do nothoing
            }
        } else {
            performSegue(withIdentifier: "backFromPrint", sender: self)
        }
    }
    
    @IBAction func deleteClicked(_ sender: Any) {
        guard canDeleteFile else { return }
        showConfirm(message: NSLocalizedString("Do you want to delete this file?", comment: "")) { (UIAlertAction) in
            guard self.canDeleteFile else { return }
            self.performSegue(withIdentifier: "backFromDelete", sender: self)
        } no: { (UIAlertAction) in
            // Do nothoing
        }
    }

    private func returnToRootFolderIfNeeded() {
        navigationController?.popToRootViewController(animated: true)
    }
    
    // MARK: - Private functions
    
    fileprivate func themeLabels() {
        let theme = Theme.currentTheme()
        let textLabelColor = theme.secondaryContentColor()
        let textColor = theme.primaryContentColor()
        
        fileTextLabel.textColor = textLabelColor
        sizeTextLabel.textColor = textLabelColor
        originTextLabel.textColor = textLabelColor
        printTimeTextLabel.textColor = textLabelColor
        uploadedTextLabel.textColor = textLabelColor
        printedTextLabel.textColor = textLabelColor

        fileNameLabel.textColor = textColor
        sizeLabel.textColor = textColor
        originLabel.textColor = textColor
        estimatedPrintTimeLabel.textColor = textColor
        uploadedDateLabel.textColor = textColor
        printedDateLabel.textColor = textColor
    }

    fileprivate func showConfirm(message: String, yes: @escaping (UIAlertAction) -> Void, no: @escaping (UIAlertAction) -> Void) {
        UIUtils.showConfirm(presenter: self, message: message, yes: yes, no: no)
    }
}
