import Foundation

let auditoryLinkEnvironment = ProcessInfo.processInfo.environment
if auditoryLinkEnvironment["AUDITORY_LINK_HEADLESS"] == "1" {
    HeadlessRunner.run()
} else {
    AuditoryLinkMenuBarApp.main()
}
