macOS Uninstaller App: Project Plan
1. Overview

A native macOS app (SwiftUI) that lets the user pick any installed application, scans the system for every leftover file related to it, rates each item for safety, shows a full preview, and only after confirmation moves the selected items to the Trash.

Goals
Pick an app by drag-and-drop or file picker.
Scan all known macOS locations for related files.
Rate each found item as safe / review / blocked.
Show a clear confirmation screen (list, sizes, total) before anything is removed.
Move items to Trash by default (undoable). Permanent delete is optional and off by default.
Keep a log of what was removed.
Non-goals (v1)
Mac App Store distribution (sandbox makes this impossible).
Removing Apple system apps or SIP-protected items.
Cleaning unrelated junk (this is not a general "cleaner").
Cloud sync, accounts, telemetry.
2. Tech Stack
Area	Choice
Language	Swift 5.9+
UI	SwiftUI (AppKit where needed)
Min macOS	13 Ventura (for SMAppService, NavigationSplitView)
Concurrency	Swift Concurrency (async/await, actors, TaskGroup)
Architecture	MVVM + small service layer
Persistence	UserDefaults for settings, JSON file for removal history
Privileged work	SMAppService helper (XPC), only for /Library items
Distribution	Developer ID signed + notarized .dmg
Tests	XCTest, plus temp-directory fixtures
3. Architecture
┌────────────────────────────────────────────┐
│                 SwiftUI Views              │
│  DropZone · ScanProgress · ResultsList ·   │
│  ConfirmSheet · SummaryView · Settings     │
└───────────────▲────────────────────────────┘
                │ observes
┌───────────────┴────────────────────────────┐
│               ViewModels                   │
│  AppPickerVM · ScanVM · UninstallVM        │
└───────────────▲────────────────────────────┘
                │ calls
┌───────────────┴────────────────────────────┐
│                 Services                   │
│  AppInspector   → reads Info.plist         │
│  Scanner        → finds candidate paths    │
│  Matcher        → scores matches           │
│  SafetyEvaluator→ classifies risk          │
│  Remover        → trash / privileged delete│
│  PermissionsChecker → Full Disk Access     │
│  HistoryStore   → log of removals          │
└────────────────────────────────────────────┘
Project structure
Uninstaller/
├── UninstallerApp.swift
├── Models/
│   ├── TargetApp.swift
│   ├── FoundItem.swift
│   ├── SafetyLevel.swift
│   └── ItemCategory.swift
├── Services/
│   ├── AppInspector.swift
│   ├── Scanner.swift
│   ├── Matcher.swift
│   ├── SafetyEvaluator.swift
│   ├── Remover.swift
│   ├── PermissionsChecker.swift
│   └── HistoryStore.swift
├── ViewModels/
│   ├── AppPickerViewModel.swift
│   ├── ScanViewModel.swift
│   └── UninstallViewModel.swift
├── Views/
│   ├── DropZoneView.swift
│   ├── ScanProgressView.swift
│   ├── ResultsListView.swift
│   ├── ConfirmationSheet.swift
│   ├── SummaryView.swift
│   └── SettingsView.swift
├── Helper/                 (privileged helper target, phase 6)
└── Tests/
4. Data Models
swift
struct TargetApp {
    let url: URL
    let name: String
    let bundleID: String
    let version: String?
    let developer: String?      // derived from bundle ID / signing info
    let isRunning: Bool
}

enum SafetyLevel { case safe, review, risky, blocked }

enum ItemCategory {
    case app, preferences, appSupport, caches, containers,
         groupContainers, logs, launchAgent, launchDaemon,
         helperTool, savedState, cookies, other
}

struct FoundItem: Identifiable {
    let id = UUID()
    let url: URL
    let category: ItemCategory
    let size: Int64
    let matchReason: String      // "Exact bundle ID", "Name match", ...
    let confidence: Double       // 0.0 to 1.0
    var safety: SafetyLevel
    var isSelected: Bool
    var needsAdmin: Bool
}
5. Core Features in Detail
5.1 App picking
Drag-and-drop zone accepting .app bundles only.
"Choose App…" button using NSOpenPanel filtered to com.apple.application-bundle, starting in /Applications.
Optional: list of all installed apps (scan /Applications, ~/Applications) with search.
Validate: bundle has Info.plist and CFBundleIdentifier.
Reject: Apple system apps (com.apple.*), apps in /System, and the uninstaller itself.
5.2 Reading app metadata (AppInspector)
Read Contents/Info.plist: CFBundleIdentifier, CFBundleName, CFBundleDisplayName, CFBundleShortVersionString, CFBundleExecutable.
Check NSRunningApplication.runningApplications(withBundleIdentifier:); ask the user to quit the app first (offer a "Quit app" button).
Extract team identifier from code signature (SecStaticCodeCreateWithPath + SecCodeCopySigningInformation) for better vendor matching.
5.3 Scanning (Scanner)

User-level (~/Library/…)

Application Support/
Caches/
Preferences/ (<bundleID>.plist, ByHost/)
Containers/<bundleID>
Group Containers/*<bundleID>* and team-ID-prefixed groups
Saved Application State/<bundleID>.savedState
Logs/, Logs/DiagnosticReports/
LaunchAgents/
Cookies/, WebKit/<bundleID>, HTTPStorages/
Application Scripts/<bundleID>
Preferences/<bundleID>.plist

System-level (/Library/…, need admin)

Application Support/
Preferences/
Caches/
LaunchAgents/, LaunchDaemons/
PrivilegedHelperTools/
Extensions/, Receipts/ (read-only, informational)

Other

/private/var/folders/**/C/<bundleID> and /T/<bundleID> (advanced, off by default)
~/.config/<name>, ~/.<name> (dotfiles, low confidence)
The .app bundle itself (including any copies elsewhere)

Implementation notes

Enumerate each location one level deep (not full recursion) and test names against match rules.
Run scans in parallel with TaskGroup; report progress through an AsyncStream.
Compute sizes lazily in the background (URLResourceKey.totalFileAllocatedSizeKey).
Never follow symlinks outside the scanned root.
5.4 Matching (Matcher)
Rule	Confidence
Filename/folder equals bundle ID, or starts with bundleID.	1.0
Group container containing bundle ID or team ID + app ID	0.9
LaunchAgent/Daemon plist whose Label or Program references the bundle ID or the app's path	0.9
Folder name equals app name exactly (case-insensitive)	0.7
Folder name equals executable name	0.6
Vendor/developer folder (e.g. Adobe)	0.3, always flagged, never auto-selected
Partial name contains	0.3
5.5 Safety evaluation (SafetyEvaluator)
Level	Color	Criteria	Default selection
Safe	Green	Confidence ≥ 0.9, in a known user location	Checked
Review	Yellow	Confidence 0.6 to 0.89, or size very large	Unchecked
Risky	Orange	Confidence < 0.6, shared vendor folder, needs admin, launch daemon / helper tool	Unchecked + warning
Blocked	Red	See below	Cannot be selected

Hard-block list

Anything under /System, /usr, /bin, /sbin, /private/etc, /Library/Apple.
Any com.apple.* item.
Anything outside the allowed scan roots (path traversal protection, canonicalize with resolvingSymlinksInPath).
Home directory root, ~/Documents, ~/Desktop, ~/Downloads, ~/Pictures, etc. (never delete user content folders themselves).
The uninstaller's own bundle and data.
Items flagged by SIP (ls -O shows restricted, check via URLResourceKey / stat flags).

Extra checks

Is the item referenced by another installed app (shared bundle ID prefix, shared group container)? → downgrade to Risky.
Is the item currently open / in use? → warn.
Is the item a symlink? → show the target, downgrade.
5.6 Confirmation screen
Header: app name, icon, version, bundle ID.
Grouped list by category with checkbox, path (reveal in Finder button), size, safety badge, match reason.
Filters: show all / safe only / needs admin.
Footer summary: "12 items · 1.4 GB will be moved to Trash" updating live as boxes change.
Warning banner if any Risky item is selected or admin rights are required.
Buttons: Cancel and Uninstall (disabled when nothing is selected). Uninstall requires a second confirmation dialog when any Review/Risky item is checked.
Optional "Dry run" toggle to export the list without deleting.
5.7 Removal (Remover)
Re-verify each path just before removal (exists, still passes the safety checks).
Quit the app if running (with user permission).
Unload launch items first: launchctl bootout for agents/daemons that are loaded.
Move user-owned items with FileManager.trashItem(at:resultingItemURL:).
For admin-owned items, send to the privileged helper (XPC) that validates paths against the same allow-list before acting.
Collect per-item results (success / failed + reason).
Show a summary: removed, failed, space freed, and a "Reveal Trash" button.
Write a history entry (JSON) with date, app, and removed paths.
5.8 Undo / history
History tab listing past uninstalls.
"Restore from Trash" using the stored resultingItemURL where the file is still in Trash.
6. Permissions & System Integration
Full Disk Access: needed to read some ~/Library items. Detect by attempting to read a protected path (e.g. ~/Library/Safari); if it fails, show an onboarding card with a button that opens x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles.
Automation / AppleEvents: only if quitting other apps via Apple Events.
Admin rights: use SMAppService to register a privileged helper (one-time approval in System Settings → Login Items). Fallback: NSAppleScript "with administrator privileges" for a single batch.
Sandbox: disabled. Hardened Runtime enabled.
Entitlements: minimal; no unnecessary ones.
7. UI Flow
Home / Drop zone: "Drop an app here or click to choose." Permission status indicator.
Scanning: progress bar, live count of items found, cancel button.
Results: grouped list with checkboxes and safety badges.
Confirm sheet: total size, warnings, Uninstall button.
Progress: per-item status.
Summary: success / failure details, undo hint, "Uninstall another app".
History & Settings: default behavior (Trash vs. delete), show advanced locations, auto-select rules, log location.

Design notes: standard macOS look, light/dark mode, keyboard shortcuts (⌘O choose app, ⌘⌫ uninstall, ⌘. cancel), VoiceOver labels, color is never the only safety indicator (use icons + text).

8. Development Phases
Phase 0: Setup (0.5 day)
[ ] Create Xcode project (macOS App, SwiftUI), disable App Sandbox, enable Hardened Runtime.
[ ] Set up Git, .gitignore, SwiftLint (optional).
[ ] Define models.
Phase 1: App picking & inspection (1 to 2 days)
[ ] Drop zone + NSOpenPanel.
[ ] AppInspector reads Info.plist, running state, team ID.
[ ] Validation + blocklist for Apple/system apps.
[ ] Unit tests with sample .app fixtures.
Phase 2: Scanner & matcher (3 to 4 days)
[ ] Define location table (user + system).
[ ] Implement parallel scanning with progress stream.
[ ] Implement matching rules and confidence scores.
[ ] Parse LaunchAgent/Daemon plists for references.
[ ] Size calculation.
[ ] Tests against a fake home directory in a temp folder.
Phase 3: Safety engine (2 days)
[ ] Hard-block rules and path canonicalization.
[ ] Safety levels and default selections.
[ ] Shared-resource detection.
[ ] Exhaustive unit tests (this is the most critical component).
Phase 4: UI (3 to 4 days)
[ ] Results list with grouping, badges, checkboxes, live totals.
[ ] Confirmation sheet with warnings and second-confirm dialog.
[ ] Progress and summary screens.
[ ] Permission onboarding screen.
Phase 5: Removal (2 days)
[ ] Trash-based removal for user items.
[ ] Re-verification before delete.
[ ] Launchctl unload.
[ ] Error handling and per-item result reporting.
[ ] History store + restore.
Phase 6: Privileged helper (2 to 3 days)
[ ] Helper target with SMAppService.
[ ] XPC protocol with strict path allow-list inside the helper.
[ ] Code-sign requirement so only the main app can talk to it.
Phase 7: Polish & testing (2 to 3 days)
[ ] Manual test on real apps (Chrome, Spotify, VS Code, Slack, Adobe apps, a LaunchDaemon-based app like a VPN).
[ ] Test on clean macOS VM and different macOS versions.
[ ] Accessibility, dark mode, localization hooks.
[ ] Icons, app name, About window.
Phase 8: Distribution (1 to 2 days)
[ ] Developer ID signing.
[ ] Notarization with notarytool, staple ticket.
[ ] Build .dmg.
[ ] Optional: Sparkle for auto-updates.

Estimated total: about 3 to 4 weeks part-time for a solid v1.

9. Testing Strategy
Unit tests: matcher scoring, safety classification, path canonicalization, blocklist (every protected path must be rejected).
Integration tests: build a fake ~/Library tree in a temp dir, run scan → verify found list → run removal → verify Trash.
Manual QA matrix:
Sandboxed app (Containers), non-sandboxed app, Electron app, app with helper tool, app with LaunchDaemon, app with shared vendor folder.
App currently running, app with spaces/unicode in name, app installed outside /Applications.
No Full Disk Access vs. with it.
Safety tests: try to trick the app (symlink pointing to ~/Documents, bundle ID like com.apple.foo, empty bundle ID) and confirm it refuses.
10. Risks & Mitigations
Risk	Mitigation
Deleting something important	Trash by default, hard blocklist, confirmation, re-verify before delete
False-positive name matches	Confidence scoring, low-confidence items unchecked by default
Shared vendor data removed	Detect other installed apps from same vendor, downgrade to Risky
Missing permissions → incomplete scan	Detect Full Disk Access and show clear guidance and warning
Privileged helper abuse	Strict allow-list inside helper, code-signing requirement check
macOS changes folder layouts	Location table kept in one data-driven file, easy to update
Notarization failures	Hardened Runtime from day one, test notarization early
11. Future Ideas (v2+)
Browse all installed apps with sizes and last-used date.
Detect and remove leftovers from apps that are already deleted (orphan scan).
Menu-bar helper and Finder extension ("Uninstall with…").
Detect login items, browser extensions, kernel/system extensions.
Export removal report (PDF/JSON).
Scheduled orphan cleanup reminders.
Localization.
12. Definition of Done (v1)
[ ] User can pick an app by drag-and-drop or file picker.
[ ] Scan finds the app's data in all listed locations in under ~10 seconds for typical apps.
[ ] Every item has a safety rating and a match reason.
[ ] Blocked items can never be removed, verified by tests.
[ ] Confirmation screen shows full list, sizes and total before any change.
[ ] Items go to Trash; failures are reported clearly.
[ ] Works with and without Full Disk Access (with clear guidance).
[ ] Signed, notarized, and installable via .dmg.
