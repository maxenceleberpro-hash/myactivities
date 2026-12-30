import Foundation
import Testing
@testable import MyactivitiesCore

/// Textes anglais : les mêmes décisions qu'en français, avec la même grammaire. Tous les tests pinnent la langue.
@Suite(.english) struct EnglishFormatTests {
    @Test func localeFollowsTheSuite() {
        #expect(!Localization.isFrench && Localization.locale.identifier == "en")
    }

    @Test func formats() {
        #expect(Format.memory(2 << 30) == "2.0 GB" && Format.memory(280 << 20) == "280 MB" && Format.disk(51_400_000_000) == "51 GB")
        #expect(Format.percent(0.004) == "< 1%" && Format.percent(0) == "0%" && Format.percent(0.834) == "83%")
        #expect(Format.time(5100) == "1 h 25 min")
    }

    @Test func pluralsAgreeWithTheNumber() {
        #expect(Format.count(0, "session", "sessions") == "0 sessions")
        #expect(Format.count(1, "session", "sessions") == "1 session")
        #expect(Format.count(2, "session", "sessions") == "2 sessions")
    }

    @Test func identifiersDoNotDependOnTheLanguage() {
        #expect(LegacyIdentifiers.key("system:Spotlight") == "system:spotlight")
        #expect(LegacyIdentifiers.key("system:Synchronisation de fichiers") == "system:file_sync")
        #expect(LegacyIdentifiers.key("detached:Google Chrome (invisible)") == "detached:Google Chrome")
        #expect(LegacyIdentifiers.key("system:spotlight") == "system:spotlight")
    }

    @Test func csvUsesCommasAndPoints() {
        #expect(Diagnosis.cell("=1+1", separator: ",") == "'=1+1")
        #expect(Diagnosis.cell("Name, \"special\"", separator: ",") == "\"Name, \"\"special\"\"\"")
    }
}

@Suite(.english) struct EnglishDiagnosisTests {
    @Test func nothingIsClaimedBeforeTheFirstMeasure() {
        for report in [Diagnosis().report(), Diagnosis().report(selection: .storage), Diagnosis().summary()] {
            #expect(report.title == "Analyzing" && report.level == .normal && report.sections.isEmpty && report.restart == nil)
        }
    }

    @Test func atRestTheMenuIsShort() {
        var mac = FakeMac(); mac.run(60)
        let report = mac.diagnosis.report()
        #expect(report.title == "Running normally" && report.detail == "No action needed" && report.selection == nil)
        #expect(report.sections.map(\.kind) == [.running])
        #expect(report.sections[0].rows.map(\.title) == ["1 iOS simulator", "Server Atlas"])
        #expect(report.sections[0].rows.map(\.buttonTitle) == ["Shut down…", "Stop…"])
    }

    @Test func criticalChipNamesTheRightCulprit() {
        var mac = FakeMac()
        mac.sample.cpu = 0.9; mac.load = [40: 0.4, 71: 0.13, 10: 0.03]; mac.run(80)
        let report = mac.diagnosis.report()
        #expect(report.title == "Processor under heavy load" && report.cause == .cpu && report.selection == .cpu)
        #expect(report.detail == "Mainly Claude Code and file sync")
        #expect(mac.item("system:file_sync") != nil)
    }

    @Test func quittingSaysWhatStops() throws {
        var mac = FakeMac(); mac.run(5)
        let docker = try #require(mac.item("app:com.docker.docker")), claude = try #require(mac.item("app:com.anthropic.claudefordesktop"))
        #expect(mac.diagnosis.button(docker)?.confirmation?.message == "4 containers will be stopped, including atlas-db, in use.")
        #expect(mac.diagnosis.button(claude)?.confirmation?.message == "3 Claude Code sessions will be stopped, including 1 active. 1 server will be stopped: Atlas (port 3000).")
    }

    @Test func severalSimulators() throws {
        var mac = FakeMac()
        mac.add(65, "/Library/Developer/PrivateFrameworks/launchd_sim"); mac.simulators[65] = Simulator(id: "B", name: "iPhone 17", platform: "iOS"); mac.run(5)
        let row = try #require(mac.rows(.running).first)
        #expect(row.title == "2 iOS simulators" && row.subtitle == "Nimbus Tests, iPhone 17" && row.buttonTitle == "Shut down…")
    }
}
