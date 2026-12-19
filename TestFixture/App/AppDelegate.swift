import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = InventoryTabs()
        window.makeKeyAndVisible()
        self.window = window
    }
}

final class InventoryState {
    var catalog = Catalog()
}

final class InventoryTabs: UITabBarController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let state = InventoryState()
        let tabs: [(Catalog.Page, String, String)] = [
            (.catalog, "Explore", "square.grid.2x2"),
            (.saved, "Saved", "bookmark"),
            (.cart, "Cart", "cart")
        ]
        viewControllers = tabs.enumerated().map { index, tab in
            let controller = CatalogController(page: tab.0, heading: tab.1, state: state)
            let navigation = UINavigationController(rootViewController: controller)
            navigation.tabBarItem = UITabBarItem(title: tab.1, image: UIImage(systemName: tab.2), tag: index)
            return navigation
        }
    }
}

final class CatalogController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let categories = UISegmentedControl(items: ["All", "Books", "Tools", "Home"])
    private let search = UITextField()
    private let sorting = UIButton(type: .system)
    private let status = UILabel()
    private let table = UITableView()
    private let emptyState = UILabel()
    private let page: Catalog.Page
    private let heading: String
    private let state: InventoryState
    private var rows: [CatalogItem] = []
    private var cheapestFirst = false

    init(page: Catalog.Page, heading: String, state: InventoryState) {
        self.page = page
        self.heading = heading
        self.state = state
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = heading
        view.backgroundColor = .systemBackground

        categories.selectedSegmentIndex = 0
        categories.addTarget(self, action: #selector(refresh), for: .valueChanged)
        categories.isHidden = page != .catalog
        search.borderStyle = .roundedRect
        search.placeholder = "Search inventory"
        search.accessibilityIdentifier = "inventory-search"
        search.autocorrectionType = .no
        search.clearButtonMode = .always
        search.returnKeyType = .search
        search.addTarget(self, action: #selector(refresh), for: .editingChanged)
        search.addTarget(self, action: #selector(finishSearch), for: .editingDidEndOnExit)
        sorting.accessibilityIdentifier = "inventory-sort"
        sorting.addTarget(self, action: #selector(toggleSort), for: .touchUpInside)
        status.accessibilityIdentifier = "inventory-status"
        table.accessibilityIdentifier = heading.lowercased() + "-inventory"
        table.dataSource = self
        table.delegate = self
        table.keyboardDismissMode = .onDrag
        emptyState.accessibilityIdentifier = "inventory-empty"
        emptyState.textAlignment = .center
        emptyState.textColor = .secondaryLabel
        emptyState.setContentHuggingPriority(UILayoutPriority(249), for: .vertical)

        let stack = UIStackView(arrangedSubviews: [categories, search, sorting, status, table, emptyState])
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: safe.topAnchor, constant: 10),
            stack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: safe.bottomAnchor)
        ])
        refresh()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refresh()
    }

    @objc private func toggleSort() {
        cheapestFirst.toggle()
        refresh()
    }

    @objc private func finishSearch() {
        search.resignFirstResponder()
    }

    @objc private func refresh() {
        let category = categories.titleForSegment(at: categories.selectedSegmentIndex)
        rows = state.catalog.visible(page, query: search.text ?? "", cheapestFirst: cheapestFirst)
        if page == .catalog && category != "All" {
            rows = rows.filter { $0.category == category }
        }
        status.text = page == .cart ? "Total: $\(state.catalog.total)" : "Results: \(rows.count)"
        sorting.setTitle(cheapestFirst ? "Sort: Price" : "Sort: Name", for: .normal)
        table.reloadData()
        table.isHidden = rows.isEmpty
        emptyState.isHidden = !rows.isEmpty
        emptyState.text = search.text?.isEmpty == false ? "No matching items" : emptyMessage
    }

    private var emptyMessage: String {
        switch page {
        case .catalog: return "No items in this category"
        case .saved: return "No saved items"
        case .cart: return "Your cart is empty"
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let item = rows[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "item") ?? UITableViewCell(
            style: .subtitle, reuseIdentifier: "item"
        )
        cell.textLabel?.text = item.name
        cell.detailTextLabel?.text = "\(item.category) · $\(item.price)"
        cell.accessibilityIdentifier = "item-\(item.id)"
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        search.resignFirstResponder()
        let detail = ItemController(item: rows[indexPath.row], owner: self)
        navigationController?.pushViewController(detail, animated: true)
    }

    func isSaved(_ item: CatalogItem) -> Bool { state.catalog.saved.contains(item.id) }
    func quantity(_ item: CatalogItem) -> Int { state.catalog.quantities[item.id, default: 0] }

    func toggleSaved(_ item: CatalogItem) {
        state.catalog.toggleSaved(item.id)
        refresh()
    }

    func adjust(_ item: CatalogItem, by delta: Int) {
        state.catalog.adjust(item.id, by: delta)
        refresh()
    }
}

final class ItemController: UIViewController {
    private let item: CatalogItem
    private unowned let owner: CatalogController
    private let save = UIButton(type: .system)
    private let add = UIButton(type: .system)
    private let remove = UIButton(type: .system)
    private let quantity = UILabel()
    private let attributes = UILabel()
    private let activity = UILabel()
    private let sections = UISegmentedControl(items: ["Overview", "Activity"])

    init(item: CatalogItem, owner: CatalogController) {
        self.item = item
        self.owner = owner
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = item.name
        view.backgroundColor = .systemBackground
        attributes.text = "\(item.category) · $\(item.price)"
        attributes.accessibilityIdentifier = "item-attributes"
        activity.accessibilityIdentifier = "item-activity"
        sections.selectedSegmentIndex = 0
        sections.addTarget(self, action: #selector(sectionChanged), for: .valueChanged)
        quantity.accessibilityIdentifier = "item-quantity"
        save.accessibilityIdentifier = "save-item"
        add.accessibilityIdentifier = "add-item"
        remove.accessibilityIdentifier = "remove-item"
        save.addTarget(self, action: #selector(toggleSave), for: .touchUpInside)
        add.addTarget(self, action: #selector(addOne), for: .touchUpInside)
        remove.addTarget(self, action: #selector(removeOne), for: .touchUpInside)
        add.setTitle("Add to cart", for: .normal)
        remove.setTitle("Remove one", for: .normal)
        let stack = UIStackView(arrangedSubviews: [sections, attributes, activity, quantity, save, add, remove])
        stack.axis = .vertical
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 30),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)
        ])
        render()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        render()
    }

    private func render() {
        save.setTitle(owner.isSaved(item) ? "Remove saved item" : "Save item", for: .normal)
        quantity.text = "Quantity: \(owner.quantity(item))"
        activity.text = owner.isSaved(item) ? "In Saved" : "No saved activity"
        sectionChanged()
        remove.isEnabled = owner.quantity(item) > 0
    }

    @objc private func sectionChanged() {
        activity.isHidden = sections.selectedSegmentIndex == 0
        attributes.isHidden = !activity.isHidden
    }

    @objc private func toggleSave() {
        owner.toggleSaved(item)
        render()
    }

    @objc private func addOne() {
        owner.adjust(item, by: 1)
        render()
    }

    @objc private func removeOne() {
        owner.adjust(item, by: -1)
        render()
    }
}
