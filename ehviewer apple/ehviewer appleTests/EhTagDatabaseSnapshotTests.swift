import Testing
import Foundation
import Observation
@_spi(Testing) import EhSettings

// MARK: - 标签库：读者不等加载

/// 标签库加载 (读 4 MB JSON + 解析 + 建索引) 曾在并发队列的 barrier 块里执行，
/// 主线程上任何一次 getTranslation 都要等它整个跑完——iPad 上启动卡 400 多毫秒。
/// 现在加载在旁边建新快照、建好再原子替换；这里守住：
/// 加载中读取立即返回、加载完能查到、安装新快照会通知观察者、建议结果不变。
@Suite(.serialized)
@MainActor
struct EhTagDatabaseSnapshotTests {

    /// 小型数据库：female / artist 各两条，misc 一条 (misc 无前缀)，rows 一条
    private static let fixture = """
    {
      "head": { "committer": { "when": "2026-12-01T00:00:00Z" } },
      "data": [
        { "namespace": "rows", "data": { "female": { "name": "女性" } } },
        { "namespace": "female", "data": {
            "big breasts": { "name": "巨乳" },
            "lingerie": { "name": "内衣 Big" },
            "stockings": { "name": "长筒袜" }
        } },
        { "namespace": "artist", "data": {
            "big artist": { "name": "大画家" }
        } },
        { "namespace": "misc", "data": {
            "bigfoot": { "name": "大脚" }
        } }
      ]
    }
    """

    private static func writeFixture() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("EhTagDatabaseSnapshotTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("eh_tag_translation.json")
        try Data(fixture.utf8).write(to: url)
        return url
    }

    private static func loadedDatabase() async throws -> EhTagDatabase {
        let db = EhTagDatabase(databaseURL: try writeFixture(), beforeParse: nil)
        await db.reload()
        return db
    }

    /// 在后台线程上等信号量，不占住主线程 (加载完成后的安装要回主线程)
    private static func wait(for semaphore: DispatchSemaphore, seconds: Double) async -> DispatchTimeoutResult {
        await withCheckedContinuation { cont in
            // 与加载队列同为 utility，等待时不构成优先级反转
            DispatchQueue.global(qos: .utility).async {
                cont.resume(returning: semaphore.wait(timeout: .now() + seconds))
            }
        }
    }

    /// (a)(b) 加载被卡住时读取立即返回未翻译结果；放行后能查到翻译
    @Test func readDuringLoadReturnsWithoutWaiting() async throws {
        let entered = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)
        let db = EhTagDatabase(databaseURL: try Self.writeFixture(), beforeParse: {
            entered.signal()
            gate.wait()
        })

        let load = Task.detached { await db.reload() }
        #expect(await Self.wait(for: entered, seconds: 5) == .success, "加载没有开始")

        // 在别的线程上读：旧设计会在这里一直等到加载结束 (而加载被 gate 卡住)
        let readDone = DispatchSemaphore(value: 0)
        let results = ResultBox()
        DispatchQueue.global(qos: .utility).async {
            results.translation = db.getTranslation("female:big breasts")
            results.translated = db.translateTags(["female:big breasts"])
            results.suggestions = db.suggest("big").count
            results.namespaceTags = db.tags(inNamespace: "female").count
            results.isLoaded = db.isLoaded
            readDone.signal()
        }
        let readResult = await Self.wait(for: readDone, seconds: 2)
        gate.signal()   // 无论如何都放行，避免测试挂死
        #expect(readResult == .success, "加载进行中读取被阻塞了")
        #expect(results.translation == nil)
        #expect(results.translated == ["female:big breasts"])
        #expect(results.suggestions == 0)
        #expect(results.namespaceTags == 0)
        #expect(results.isLoaded == false)

        await load.value
        #expect(db.isLoaded)
        #expect(db.version == "2026-12-01T00:00:00Z")
        #expect(db.getTranslation("female:big breasts") == "巨乳")
    }

    /// (c) 读接口登记的观察会在新快照安装时触发，并且在主线程上触发
    @Test func installingSnapshotNotifiesObserversOnMainThread() async throws {
        let db = EhTagDatabase(databaseURL: try Self.writeFixture(), beforeParse: nil)
        let fired = FiredBox()

        withObservationTracking {
            _ = db.getTranslation("female:big breasts")
        } onChange: {
            fired.count += 1
            fired.onMainThread = Thread.isMainThread
        }

        #expect(fired.count == 0)
        await db.reload()
        #expect(fired.count == 1)
        #expect(fired.onMainThread == true)
        #expect(db.getTranslation("female:big breasts") == "巨乳")
        #expect(db.loadGeneration > 0)
    }

    /// (d) 翻译：全称与缩写都能查，大小写无关
    @Test func translationsCoverFullAndAbbreviatedKeys() async throws {
        let db = try await Self.loadedDatabase()
        #expect(db.getTranslation("female:big breasts") == "巨乳")
        #expect(db.getTranslation("f:big breasts") == "巨乳")
        #expect(db.getTranslation("Female:Big Breasts") == "巨乳")
        #expect(db.getTranslation("a:big artist") == "大画家")
        #expect(db.getTranslation("rows:female") == "女性")
        #expect(db.getTranslation("n:female") == "女性")
        #expect(db.getTranslation("bigfoot") == "大脚")
        #expect(db.getTranslation("unknown") == nil)
        #expect(db.translateTags(["f:stockings", "unknown"]) == ["长筒袜", "unknown"])
        let pair = db.getTagWithTranslation("female:lingerie")
        #expect(pair.english == "female:lingerie")
        #expect(pair.chinese == "内衣 Big")
    }

    /// (d) suggest：先前缀阶段，再子串 / 中文阶段；缩写键不进建议
    @Test func suggestOrderAndAbbreviationExclusion() async throws {
        let db = try await Self.loadedDatabase()

        // 前缀阶段只有 bigfoot；其余按排序键的子串 / 中文匹配补上
        #expect(db.suggest("big").map(\.english) ==
                ["bigfoot", "artist:big artist", "female:big breasts", "female:lingerie"])
        #expect(db.suggest("big").first?.chinese == "大脚")

        // 缩写查询按全称前缀匹配，结果只有全称形式
        #expect(db.suggest("f:big").map(\.english) == ["female:big breasts"])
        #expect(db.suggest("f:").map(\.english) ==
                ["female:big breasts", "female:lingerie", "female:stockings"])

        // 中文匹配
        #expect(db.suggest("巨乳").map(\.english) == ["female:big breasts"])

        // 上限
        #expect(db.suggest("big", limit: 2).map(\.english) == ["bigfoot", "artist:big artist"])

        // 任何建议里都不出现缩写键
        let all = db.suggest("i", limit: 100).map(\.english)
        #expect(!all.isEmpty)
        #expect(all.allSatisfy { !$0.hasPrefix("f:") && !$0.hasPrefix("a:") && !$0.hasPrefix("n:") })
        #expect(db.suggest("").isEmpty)
    }

    /// (d) 按命名空间列出标签
    @Test func tagsInNamespace() async throws {
        let db = try await Self.loadedDatabase()
        #expect(db.tags(inNamespace: "female").map(\.english) ==
                ["female:big breasts", "female:lingerie", "female:stockings"])
        #expect(db.tags(inNamespace: "female", filter: "big").map(\.english) ==
                ["female:big breasts", "female:lingerie"])
        #expect(db.tags(inNamespace: "female", filter: "长筒").map(\.chinese) == ["长筒袜"])
        #expect(db.tags(inNamespace: "female", limit: 1).map(\.english) == ["female:big breasts"])
        #expect(db.tags(inNamespace: "male").isEmpty)
        // misc 标签没有命名空间前缀，不在按命名空间列出的范围内 (与之前一致)
        #expect(db.availableNamespaces() == ["female", "artist"])
    }
}

private final class ResultBox: @unchecked Sendable {
    var translation: String?
    var translated: [String] = []
    var suggestions = -1
    var namespaceTags = -1
    var isLoaded: Bool?
}

private final class FiredBox: @unchecked Sendable {
    var count = 0
    var onMainThread: Bool?
}
