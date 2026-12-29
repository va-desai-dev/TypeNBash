import Foundation
@testable import TypeNBash

@main
struct ProjectFolderIntegrationChecks {
    @MainActor static func main() async throws {
        setbuf(stdout, nil)
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("project-folder-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let defaultsName = "ProjectFolders-\(UUID())"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let store = ProjectStore(defaults: defaults)
        let session = WindowSession(localRoot: root)
        defer { session.close() }
        let picker = ProjectPickerModel(session: session, profiles: SSHProfileStore(defaults: defaults), store: store)
        picker.setupMode = .newFolder
        picker.directoryPath = root.path
        picker.name = "Project café"
        picker.saveAndOpen {}
        await wait(picker)
        let projectRoot = root.appendingPathComponent("Project café", isDirectory: true)
        check(picker.error == nil && session.rootDirectory.path == projectRoot.resolvingSymlinksInPath().path,
              "Creates and opens the named folder")
        check(try fm.contentsOfDirectory(atPath: projectRoot.path).isEmpty,
              "A new workspace contains no generated files or folders")
        let created = store.projects[0]
        for invalid in ["Project café", ".", "..", "one/two", "../escape"] {
            picker.name = invalid
            picker.saveAndOpen { fatalError("Invalid or existing folder opened") }
            await wait(picker)
            check(picker.error != nil && store.projects == [created] && session.activeProject?.id == created.id,
                  "Refuses \(invalid) without switching or saving")
        }

        let folder = root.appendingPathComponent("existing", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let legacyFile = folder.appendingPathComponent(".typenbash.json")
        let legacyData = Data(#"{"version":1,"name":"Ignored","outputDirectory":"results"}"#.utf8)
        try legacyData.write(to: legacyFile)
        picker.setupMode = .openFolder
        picker.directoryPath = folder.path
        picker.name = ""
        picker.saveAndOpen {}
        await wait(picker)
        check(picker.error == nil && session.activeProject?.name == "existing",
              "The folder name is the default even with a legacy file")
        let savedID = session.activeProject?.id
        picker.name = "My workspace"
        picker.saveAndOpen {}
        await wait(picker)
        check(store.projects.count == 2 && store.recents.first?.id == savedID && store.recents.first?.name == picker.name,
              "A custom name updates the existing recent project")
        check(try Data(contentsOf: legacyFile) == legacyData, "Renaming leaves the legacy file untouched")

        // Simulate a saved project from a version that cached the file in UserDefaults.
        let key = "TypeNBash.projects"
        var records = try JSONSerialization.jsonObject(with: defaults.data(forKey: key)!) as! [[String: Any]]
        records[0]["manifest"] = try JSONSerialization.jsonObject(with: legacyData)
        defaults.set(try JSONSerialization.data(withJSONObject: records), forKey: key)
        let restored = ProjectStore(defaults: defaults)
        check(restored.recents.first?.id == savedID && restored.recents.first?.name == "My workspace",
              "Old preferences retain project identity and display name")
        let malformed = Data("not json".utf8)
        try malformed.write(to: legacyFile)
        session.closeProject()
        let reopened = ProjectPickerModel(session: session, profiles: picker.profiles, store: restored)
        reopened.openSaved(restored.recents[0]) {}
        await wait(reopened)
        check(reopened.error == nil && session.activeProject?.id == savedID && session.activeProject?.name == "My workspace",
              "Saved projects reopen regardless of legacy file contents")
        let updated = try JSONSerialization.jsonObject(with: defaults.data(forKey: key)!) as! [[String: Any]]
        check(updated[0]["manifest"] == nil, "ProjectStore persists only current metadata")

        reopened.directoryPath = legacyFile.path
        reopened.saveAndOpen { fatalError("File path opened as a project") }
        await wait(reopened)
        check(reopened.error != nil && restored.projects.count == 2 && session.activeProject?.id == savedID,
              "A file path cannot open or replace a project")
        restored.delete(restored.recents[0])
        check(try Data(contentsOf: legacyFile) == malformed, "Removing a recent project preserves files on disk")
        print("Project folder integration checks passed")
    }

    @MainActor static func wait(_ model: ProjectPickerModel) async {
        while model.isBusy { try? await Task.sleep(for: .milliseconds(10)) }
    }

    static func check(_ condition: Bool, _ message: String) {
        guard condition else { fatalError(message) }
        print("PASS: \(message)")
    }
}
