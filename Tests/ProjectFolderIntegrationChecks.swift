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
        let project = restored.recents[0]
        check(!project.trustsLanguageServers(at: folder), "Legacy projects start untrusted")
        restored.setLanguageServerTrust(true, for: project.id, at: folder)
        var renamed = project
        renamed.name = "New name"
        let trusted = restored.save(renamed)!
        check(trusted.trustsLanguageServers(at: folder) && !trusted.trustsLanguageServers(at: projectRoot),
              "A display name change preserves approval only for the original directory")
        check(!restored.projects.first(where: { $0.id == created.id })!.trustsLanguageServers(at: projectRoot),
              "Approval does not affect another project")
        let moved = root.appendingPathComponent("moved")
        try fm.moveItem(at: folder, to: moved)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        check(!trusted.trustsLanguageServers(at: folder), "A new directory at the old path cannot inherit approval")
        try fm.removeItem(at: folder)
        try fm.moveItem(at: moved, to: folder)
        var repointed = trusted
        repointed.directoryPath = projectRoot.path
        restored.save(repointed)
        check(!restored.save(trusted)!.trustsLanguageServers(at: folder), "Repointing clears approval even after a stale save")
        restored.setLanguageServerTrust(true, for: project.id, at: folder)
        restored.delete(trusted)
        check(!ProjectStore(defaults: defaults).projects.contains { $0.id == project.id }, "Deleting a project forgets trust")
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
