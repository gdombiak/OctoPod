import UIKit

class ThemedUITableViewController: UITableViewController {

    var currentTheme: Theme.ThemeChoice!

    var showsSectionCards: Bool { false }

    func showsCardBackground(at indexPath: IndexPath) -> Bool { true }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        // Remember current theme so we know when to repaint
        currentTheme = Theme.currentTheme()
        if showsSectionCards {
            tableView.separatorStyle = .none
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard showsSectionCards, let visibleRows = tableView.indexPathsForVisibleRows else { return }
        // A plugin or printer-profile update can reveal zero-height rows without redisplaying their neighbors.
        for indexPath in visibleRows {
            if let cell = tableView.cellForRow(at: indexPath) {
                styleSectionCard(for: cell, at: indexPath)
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        ThemeUIUtils.applyTheme(table: tableView, staticCells: staticCells())
        if showsSectionCards {
            tableView.backgroundColor = Theme.currentTheme().backgroundColor()
        }
        ThemeUIUtils.styleContentButtons(in: view)

        if currentTheme != Theme.currentTheme() {
            tableView.reloadData()
            currentTheme = Theme.currentTheme()
        }
    }
    
    // MARK: - Table operations

    override func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        ThemeUIUtils.themeCell(cell: cell)
        if showsSectionCards {
            styleSectionCard(for: cell, at: indexPath)
        }
    }

    private func styleSectionCard(for cell: UITableViewCell, at indexPath: IndexPath) {
        guard showsCardBackground(at: indexPath) else {
            cell.backgroundColor = .clear
            if cell.backgroundView is SectionCardRowBackground { cell.backgroundView = nil }
            if cell.selectedBackgroundView is SectionCardRowBackground { cell.selectedBackgroundView = nil }
            return
        }
        let rows = 0..<tableView.numberOfRows(inSection: indexPath.section)
        let isVisibleCardRow = { [self] (row: Int) in
            let path = IndexPath(row: row, section: indexPath.section)
            return showsCardBackground(at: path) && tableView.rectForRow(at: path).height > 0
        }
        SectionCardRowBackground.apply(to: cell, in: tableView,
                                       firstRow: rows.first(where: isVisibleCardRow) == indexPath.row,
                                       lastRow: rows.last(where: isVisibleCardRow) == indexPath.row)
    }

    static func sectionHeaderFont(for traits: UITraitCollection, maximumPointSize: CGFloat? = nil) -> UIFont {
        let metrics = UIFontMetrics(forTextStyle: .subheadline)
        let base = UIFont.systemFont(ofSize: 15, weight: .semibold)
        if let maximumPointSize {
            return metrics.scaledFont(for: base, maximumPointSize: maximumPointSize, compatibleWith: traits)
        }
        return metrics.scaledFont(for: base, compatibleWith: traits)
    }

    func sectionHeaderFont(for traits: UITraitCollection) -> UIFont {
        Self.sectionHeaderFont(for: traits)
    }

    func sectionHeaderHeight(for title: String?, in tableView: UITableView, minimumHeight: CGFloat = 36) -> CGFloat {
        guard let title, !title.isEmpty else {
            return .leastNonzeroMagnitude
        }
        let font = sectionHeaderFont(for: tableView.traitCollection)
        let safeWidth = tableView.safeAreaLayoutGuide.layoutFrame.width
        let width = max((safeWidth > 1 ? safeWidth : tableView.bounds.width) - 40, 40)
        let textHeight = (title as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        ).height
        return max(minimumHeight, ceil(textHeight) + 18)
    }

    override func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        if let header = view as? UITableViewHeaderFooterView {
            header.textLabel?.textColor = Theme.currentTheme().tableHeaderFooterTextColor()
            guard header.textLabel?.isHidden != true else { return }
            if let title = self.tableView(tableView, titleForHeaderInSection: section), !title.isEmpty {
                header.textLabel?.text = title
            }
            header.textLabel?.font = sectionHeaderFont(for: tableView.traitCollection)
            header.textLabel?.numberOfLines = 0
            header.textLabel?.lineBreakMode = .byWordWrapping
        }
    }
    
    override func tableView(_ tableView: UITableView, willDisplayFooterView view: UIView, forSection section: Int) {
        if let view = view as? UITableViewHeaderFooterView {
            view.textLabel?.textColor = Theme.currentTheme().tableHeaderFooterTextColor()
        }
    }
    
    // MARK: - Abstract methods
    
    func staticCells() -> Bool {
        return false
    }
}

/// A grouped surface that leaves the table's storyboard constraints and hit areas intact.
final class SectionCardRowBackground: UIView {
    static let horizontalMargin: CGFloat = 8
    static let cornerRadius: CGFloat = 14

    private let surface = UIView()
    private let divider = UIView()
    private var horizontalInsets = UIEdgeInsets.zero

    static func apply(to footer: UIView) {
        footer.backgroundColor = .clear
        let background: SectionCardRowBackground
        if let existing = footer.subviews.first as? SectionCardRowBackground {
            background = existing
        } else {
            background = SectionCardRowBackground()
            background.translatesAutoresizingMaskIntoConstraints = false
            footer.insertSubview(background, at: 0)
            NSLayoutConstraint.activate([
                background.leadingAnchor.constraint(equalTo: footer.safeAreaLayoutGuide.leadingAnchor),
                background.trailingAnchor.constraint(equalTo: footer.safeAreaLayoutGuide.trailingAnchor),
                background.topAnchor.constraint(equalTo: footer.topAnchor),
                background.bottomAnchor.constraint(equalTo: footer.bottomAnchor)
            ])
        }
        let theme = Theme.currentTheme()
        background.configure(fill: theme.cellBackgroundColor(), separator: .clear,
                             firstRow: true, lastRow: true, insets: .zero)
    }

    static func apply(to cell: UITableViewCell, in tableView: UITableView, firstRow: Bool, lastRow: Bool) {
        cell.backgroundColor = .clear
        let theme = Theme.currentTheme()
        // UIKit can translate the cell while a swipe action is open.
        let safeArea = tableView.safeAreaInsets
        let insets = UIEdgeInsets(top: 0, left: safeArea.left, bottom: 0, right: safeArea.right)
        let background = cell.backgroundView as? SectionCardRowBackground ?? SectionCardRowBackground()
        background.configure(fill: theme.cellBackgroundColor(), separator: theme.separatorColor(),
                             firstRow: firstRow, lastRow: lastRow, insets: insets)
        if cell.backgroundView !== background {
            cell.backgroundView = background
        }
        if tableView.allowsSelection && cell.selectionStyle != .none {
            let selection = cell.selectedBackgroundView as? SectionCardRowBackground ?? SectionCardRowBackground()
            selection.configure(fill: theme.separatorColor(), separator: .clear,
                                firstRow: firstRow, lastRow: lastRow, insets: insets)
            if cell.selectedBackgroundView !== selection {
                cell.selectedBackgroundView = selection
            }
        }
    }

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        clipsToBounds = true
        surface.layer.cornerCurve = .continuous
        addSubview(surface)
        surface.addSubview(divider)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(fill: UIColor, separator: UIColor, firstRow: Bool, lastRow: Bool, insets: UIEdgeInsets) {
        surface.backgroundColor = fill
        divider.backgroundColor = separator
        divider.isHidden = lastRow
        var corners: CACornerMask = []
        if firstRow {
            corners.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner])
        }
        if lastRow {
            corners.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
        }
        surface.layer.cornerRadius = corners.isEmpty ? 0 : Self.cornerRadius
        surface.layer.maskedCorners = corners
        if horizontalInsets != insets {
            horizontalInsets = insets
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset = Self.horizontalMargin
        let pixel = 1 / max(traitCollection.displayScale, 1)
        let left = inset + horizontalInsets.left
        let right = inset + horizontalInsets.right
        surface.frame = CGRect(x: bounds.minX + left, y: bounds.minY,
                               width: max(0, bounds.width - left - right), height: bounds.height)
        divider.frame = CGRect(x: inset, y: max(0, surface.bounds.height - pixel),
                               width: max(0, surface.bounds.width - 2 * inset), height: pixel)
    }
}

