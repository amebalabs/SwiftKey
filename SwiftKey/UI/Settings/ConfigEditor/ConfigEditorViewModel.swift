import SwiftUI
import Combine
import os
import SwiftKeyCore
import Yams

class ConfigEditorViewModel: ObservableObject {
    @Published var reviewingLegacyMenu = false
    @Published var showsList = false
    @Published var menuItems: [MenuItem] = []
    @Published var selectedItem: MenuItem?
    @Published var selectedItemPath: IndexPath?
    @Published var hasUnsavedChanges = false
    @Published var validationErrors: [UUID: [ValidationError]] = [:]
    @Published var isLoading = false
    @Published var errorMessage: String?
    
    let configManager: ConfigManager
    /// Approves the commands typed here once they are saved. Without it nothing is approved.
    private let approvalGate: ApprovalGate?
    /// The `shell://` and `dynamic://` action last typed in the inspector for each item since the
    /// last save, by item id. Only these are approved on save, and only while the item still holds
    /// them: a command that came from an outside edit or an import, or a draft passed through while
    /// typing, still asks before it runs.
    private(set) var typedCommands: [UUID: String] = [:]
    private let undoManager = UndoManager()
    private var cancellables = Set<AnyCancellable>()
    private var originalItems: [MenuItem] = []
    
    struct ValidationError: Identifiable {
        let id = UUID()
        let field: String
        let message: String
        let severity: Severity
        
        enum Severity {
            case error, warning, info
        }
    }
    
    init(configManager: ConfigManager, approvalGate: ApprovalGate? = nil) {
        self.configManager = configManager
        self.approvalGate = approvalGate
        // Refresh diagnostics when another Settings page changes a layout or shortcut.
        // Keep the current draft, selection and undo stack intact.
        configManager.$launcherConfig.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.validateAll() }
            .store(in: &cancellables)
    }
    
    func loadConfiguration() {
        isLoading = true
        errorMessage = nil
        
        configManager.loadConfiguration()
            .receive(on: DispatchQueue.main)
            .sink(
                receiveCompletion: { [weak self] completion in
                    self?.isLoading = false
                    if case .failure(let error) = completion {
                        self?.errorMessage = error.localizedDescription
                        AppLogger.config.error("Failed to load configuration: \(error)")
                    }
                },
                receiveValue: { [weak self] items in
                    self?.undoManager.removeAllActions()
                    self?.menuItems = items
                    self?.selectItem(id: nil)
                    self?.originalItems = items
                    self?.hasUnsavedChanges = false
                    self?.validateAll()
                }
            )
            .store(in: &cancellables)
    }
    
    func saveConfiguration() {
        guard hasUnsavedChanges else { return }
        validateAll()
        guard !validationErrors.values.joined().contains(where: { $0.severity == .error }) else { return }
        
        isLoading = true
        errorMessage = nil
        
        // Remember current selection
        let currentSelectedId = selectedItem?.id
        let currentSelectedPath = selectedItemPath
        
        configManager.saveConfiguration(menuItems, replacing: originalItems)
            .receive(on: DispatchQueue.main)
            .sink(
                receiveCompletion: { [weak self] completion in
                    self?.isLoading = false
                    if case .failure(let error) = completion {
                        self?.errorMessage = error.localizedDescription
                        AppLogger.config.error("Failed to save configuration: \(error)")
                    }
                },
                receiveValue: { [weak self] in
                    guard let self = self else { return }
                    self.originalItems = self.menuItems
                    self.hasUnsavedChanges = false
                    // Delivered on the main queue (`receive(on:)` above).
                    MainActor.assumeIsolated { self.approveTypedCommands() }
                    AppLogger.config.info("Configuration saved successfully")
                    
                    // Restore selection
                    if let selectedId = currentSelectedId {
                        self.selectedItem = self.findMenuItem(with: selectedId, in: self.menuItems)
                        self.selectedItemPath = currentSelectedPath
                    }
                }
            )
            .store(in: &cancellables)
    }
    
    /// Approves the typed commands that their items still hold in the saved config.
    @MainActor
    func approveTypedCommands() {
        let typed = typedCommands.compactMap { id, action in
            findMenuItem(with: id, in: menuItems)?.action == action ? action : nil
        }
        typedCommands = [:]
        guard let approvalGate, !typed.isEmpty else { return }
        do {
            try approvalGate.approveTyped(typed)
        } catch {
            AppLogger.config.error("Failed to save approvals of typed commands: \(error)")
            errorMessage = "Saved, but the approval of the typed commands was not saved: \(error.localizedDescription)"
        }
    }

    func discardChanges() {
        typedCommands = [:]
        undoManager.removeAllActions()
        menuItems = originalItems
        hasUnsavedChanges = false
        selectedItem = nil
        selectedItemPath = nil
        validateAll()
    }
    
    // MARK: - Menu Item Operations
    
    func addMenuItem(at indexPath: IndexPath? = nil) {
        let newItem = MenuItem(
            key: "",
            icon: "star",
            title: "New Item",
            action: "launch:///Applications/Calculator.app",
            sticky: nil,
            notify: nil,
            batch: nil,
            hidden: nil,
            submenu: nil,
            hotkey: nil
        )
        
        registerUndo()
        
        if let indexPath = indexPath {
            insertMenuItem(newItem, at: indexPath)
        } else {
            menuItems.append(newItem)
        }
        
        hasUnsavedChanges = true
        selectItem(id: newItem.id)
        validateAll()
    }
    
    func deleteMenuItem(at indexPath: IndexPath) {
        registerUndo()
        
        if let item = removeMenuItem(at: indexPath) {
            if selectedItem?.id == item.id {
                selectedItem = nil
                selectedItemPath = nil
            }
            hasUnsavedChanges = true
            validateAll()
        }
    }
    
    func updateMenuItem(_ item: MenuItem) {
        registerUndo()
        
        if let indexPath = findIndexPath(for: item) {
            if let action = item.action, CodeRequest(action: action) != nil,
               action != findMenuItem(with: item.id, in: menuItems)?.action {
                typedCommands[item.id] = action
            }
            updateMenuItem(item, at: indexPath)
            hasUnsavedChanges = true
            
            // Find the updated item from the tree and update selectedItem
            if selectedItem?.id == item.id {
                selectedItem = findMenuItem(with: item.id, in: menuItems)
            }
            
            // Validate all items to check for duplicate keys
            validateAll()
        }
    }
    
    private func findMenuItem(with id: UUID, in items: [MenuItem]) -> MenuItem? {
        for item in items {
            if item.id == id {
                return item
            }
            if let submenu = item.submenu,
               let found = findMenuItem(with: id, in: submenu) {
                return found
            }
        }
        return nil
    }
    
    func moveMenuItem(from source: IndexPath, to destination: IndexPath) {
        registerUndo()
        
        if let item = removeMenuItem(at: source) {
            insertMenuItem(item, at: destination)
            selectItem(id: item.id)
            hasUnsavedChanges = true
            validateAll()
        }
    }
    
    func selectItem(id: UUID?) {
        selectedItem = id.flatMap { findMenuItem(with: $0, in: menuItems) }
        selectedItemPath = selectedItem.flatMap(findIndexPath)
    }

    func applySequenceEdit(_ items: [MenuItem], selecting id: UUID?) {
        guard menuItems != items else { return }
        registerUndo()
        menuItems = items
        selectItem(id: id)
        hasUnsavedChanges = true
        validateAll()
    }

    // MARK: - Validation

    
    func validateAll() {
        validationErrors.removeAll()
        validateMenuItems(menuItems, parentPath: [])
        // Global hotkeys must be unique across the whole menu and differ from the main hotkey.
        let mainHotkey = Hotkey(string: AppPaths.defaults.string(forKey: SettingsStore.mainHotkeyKey) ?? "")
        for (id, message) in HotkeyRules.conflicts(in: menuItems, mainHotkey: mainHotkey, assignments: HotkeyAssignments(configManager.launcherConfig)) {
            validationErrors[id, default: []].append(ValidationError(field: "hotkey", message: message, severity: .error))
        }
    }
    
    func validateItem(_ item: MenuItem) {
        validationErrors[item.id] = validateMenuItem(item)
    }
    
    private func validateMenuItems(_ items: [MenuItem], parentPath: [String]) {
        var seenKeys = Set<String>()
        
        for item in items {
            var errors: [ValidationError] = []
            
            // Key validation
            if item.key.isEmpty {
                errors.append(ValidationError(field: "key", message: "Key is required", severity: .error))
            } else if SequenceKey.normalize(item.key) == nil {
                errors.append(ValidationError(field: "key", message: ConfigValidator.invalidKeyMessage, severity: .error))
            } else if seenKeys.contains(SequenceKey.normalize(item.key) ?? item.key) {
                errors.append(ValidationError(field: "key", message: "Duplicate key at this level", severity: .error))
            } else {
                seenKeys.insert(SequenceKey.normalize(item.key) ?? item.key)
            }
            
            // Title validation
            if item.title.isEmpty {
                errors.append(ValidationError(field: "title", message: "Title is required", severity: .error))
            }
            
            // Action validation
            if let action = item.action {
                errors.append(contentsOf: validateAction(action))
            } else if item.submenu == nil || item.submenu!.isEmpty {
                errors.append(ValidationError(field: "action", message: "Item must have either an action or submenu", severity: .warning))
            }
            
            // Hotkey validation
            if let hotkey = item.hotkey, let problem = HotkeyRules.problem(hotkey) {
                errors.append(ValidationError(field: "hotkey", message: problem, severity: .error))
            }

            // Icon validation
            if let icon = item.icon, !icon.isEmpty {
                // TODO: Validate against SF Symbols list
            }
            
            // Batch validation
            if item.batch == true && (item.submenu?.isEmpty ?? true) {
                errors.append(ValidationError(field: "batch", message: "Batch items must have submenu items", severity: .error))
            }
            
            if errors.isEmpty {
                validationErrors.removeValue(forKey: item.id)
            } else {
                validationErrors[item.id] = errors
            }
            
            // Validate submenu
            if let submenu = item.submenu {
                validateMenuItems(submenu, parentPath: parentPath + [item.key])
            }
        }
    }
    
    private func validateMenuItem(_ item: MenuItem) -> [ValidationError] {
        var errors: [ValidationError] = []
        
        if item.key.isEmpty {
            errors.append(ValidationError(field: "key", message: "Key is required", severity: .error))
        } else if SequenceKey.normalize(item.key) == nil {
            errors.append(ValidationError(field: "key", message: ConfigValidator.invalidKeyMessage, severity: .error))
        }
        
        if item.title.isEmpty {
            errors.append(ValidationError(field: "title", message: "Title is required", severity: .error))
        }
        
        if let action = item.action {
            errors.append(contentsOf: validateAction(action))
        }
        
        return errors
    }
    
    private func validateAction(_ action: String) -> [ValidationError] {
        var errors: [ValidationError] = []
        
        if ["panel://", "window://", "layout://"].contains(where: { action.hasPrefix($0) }) {
            if case .layout(let name) = LauncherAction(action),
               configManager.launcherConfig.windowManagement.layout(named: name) == nil {
                errors.append(ValidationError(field: "action", message: WindowLayoutRules.Problem.notFound(name).description, severity: .error))
            } else if LauncherAction(action) == nil {
                errors.append(ValidationError(field: "action", message: "Choose a valid launcher action", severity: .error))
            }
        } else if action.hasPrefix("launch://") {
            let target = LaunchTarget(String(action.dropFirst("launch://".count)))
            if target.resolve() == nil {
                errors.append(ValidationError(field: "action", message: "Application not found", severity: .error))
            }
        } else if action.hasPrefix("open://") {
            let urlString = String(action.dropFirst("open://".count))
            if URL(string: urlString) == nil {
                errors.append(ValidationError(field: "action", message: "Invalid URL format", severity: .error))
            }
        } else if action.hasPrefix("shell://") {
            let command = String(action.dropFirst("shell://".count))
            if command.filter({ $0 == "\"" || $0 == "'" }).count % 2 != 0 {
                errors.append(ValidationError(field: "action", message: "Shell command has unbalanced quotes", severity: .warning))
            }
        } else if action.hasPrefix("dynamic://") {
            let scriptPath = String(action.dropFirst("dynamic://".count))
            let expandedPath = (scriptPath as NSString).expandingTildeInPath
            if !FileManager.default.fileExists(atPath: expandedPath) {
                errors.append(ValidationError(field: "action", message: "Script not found", severity: .error))
            }
        }
        
        return errors
    }
    
    // MARK: - Import/Export
    
    func importConfiguration(from url: URL, completion: @escaping (Bool) -> Void) {
        guard url.startAccessingSecurityScopedResource() else {
            errorMessage = "Cannot access the selected file"
            completion(false)
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        
        do {
            let yamlString = try String(contentsOf: url, encoding: .utf8)
            let decoder = YAMLDecoder()
            let importedItems = try decoder.decode([MenuItem].self, from: yamlString)
            
            // Store the imported items temporarily for confirmation
            // The UI will show a confirmation dialog and call confirmImport if user accepts
            self.pendingImportItems = importedItems
            self.pendingImportName = url.lastPathComponent
            completion(true)
        } catch {
            errorMessage = "Failed to import configuration: \(error.localizedDescription)"
            AppLogger.config.error("Failed to import configuration from \(url): \(error)")
            completion(false)
        }
    }
    
    private var pendingImportItems: [MenuItem]?
    private var pendingImportName: String?
    
    @MainActor
    func confirmImport() {
        guard let items = pendingImportItems else { return }
        do {
            try approvalGate?.recordImportedFile(named: pendingImportName ?? "", items: items)
        } catch {
            AppLogger.config.error("Failed to record the origin of imported commands: \(error)")
        }
        
        registerUndo()
        menuItems = items
        hasUnsavedChanges = true
        validateAll()
        pendingImportItems = nil
        AppLogger.config.info("Configuration imported successfully")
    }
    
    // MARK: - Undo/Redo
    
    private func registerUndo() {
        let currentItems = menuItems
        let selection = selectedItem?.id
        undoManager.registerUndo(withTarget: self) { target in
            target.registerUndo()
            target.menuItems = currentItems
            target.selectItem(id: selection)
            target.hasUnsavedChanges = true
            target.validateAll()
        }
    }
    
    func undo() {
        undoManager.undo()
    }
    
    func redo() {
        undoManager.redo()
    }
    
    var canUndo: Bool { undoManager.canUndo }
    var canRedo: Bool { undoManager.canRedo }
    
    // MARK: - Helper Methods
    
    private func findIndexPath(for item: MenuItem) -> IndexPath? {
        func search(in items: [MenuItem], currentPath: [Int]) -> IndexPath? {
            for (index, menuItem) in items.enumerated() {
                if menuItem.id == item.id {
                    return IndexPath(indexes: currentPath + [index])
                }
                if let submenu = menuItem.submenu,
                   let found = search(in: submenu, currentPath: currentPath + [index]) {
                    return found
                }
            }
            return nil
        }
        return search(in: menuItems, currentPath: [])
    }
    
    private func menuItem(at indexPath: IndexPath) -> MenuItem? {
        var current = menuItems
        for (offset, index) in indexPath.enumerated() {
            guard index < current.count else { return nil }
            if offset == indexPath.count - 1 {
                return current[index]
            }
            current = current[index].submenu ?? []
        }
        return nil
    }
    
    private func removeMenuItem(at indexPath: IndexPath) -> MenuItem? {
        var current = menuItems
        var parents: [(items: [MenuItem], index: Int)] = []
        
        for (offset, index) in indexPath.enumerated() {
            guard index < current.count else { return nil }
            
            if offset == indexPath.count - 1 {
                let removed = current.remove(at: index)
                
                // Update the tree
                if parents.isEmpty {
                    menuItems = current
                } else {
                    // Rebuild the tree with the modification
                    rebuildTree(parents: parents, newItems: current)
                }
                
                return removed
            }
            
            parents.append((items: current, index: index))
            current = current[index].submenu ?? []
        }
        
        return nil
    }
    
    private func insertMenuItem(_ item: MenuItem, at indexPath: IndexPath) {
        if indexPath.isEmpty {
            menuItems.append(item)
            return
        }
        
        var current = menuItems
        var parents: [(items: [MenuItem], index: Int)] = []
        
        for (offset, index) in indexPath.enumerated() {
            if offset == indexPath.count - 1 {
                current.insert(item, at: min(index, current.count))
                
                // Update the tree
                if parents.isEmpty {
                    menuItems = current
                } else {
                    rebuildTree(parents: parents, newItems: current)
                }
                return
            }
            
            guard index < current.count else { return }
            parents.append((items: current, index: index))
            
            let menuItem = current[index]
            current = menuItem.submenu ?? []
        }
    }
    
    private func updateMenuItem(_ item: MenuItem, at indexPath: IndexPath) {
        var current = menuItems
        var parents: [(items: [MenuItem], index: Int)] = []
        
        for (offset, index) in indexPath.enumerated() {
            guard index < current.count else { return }
            
            if offset == indexPath.count - 1 {
                current[index] = item
                
                // Update the tree
                if parents.isEmpty {
                    menuItems = current
                } else {
                    rebuildTree(parents: parents, newItems: current)
                }
                return
            }
            
            parents.append((items: current, index: index))
            current = current[index].submenu ?? []
        }
    }
    
    private func rebuildTree(parents: [(items: [MenuItem], index: Int)], newItems: [MenuItem]) {
        var current = newItems
        
        for (parentItems, parentIndex) in parents.reversed() {
            var updatedParent = parentItems
            // Create a new item preserving all properties
            let originalItem = updatedParent[parentIndex]
            let updatedItem = MenuItem(
                id: originalItem.id,
                key: originalItem.key,
                icon: originalItem.icon,
                title: originalItem.title,
                action: originalItem.action,
                sticky: originalItem.sticky,
                notify: originalItem.notify,
                batch: originalItem.batch,
                hidden: originalItem.hidden,
                submenu: current,  // Only update the submenu
                hotkey: originalItem.hotkey
            )
            updatedParent[parentIndex] = updatedItem
            current = updatedParent
        }
        
        menuItems = current
    }
}