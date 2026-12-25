import Foundation
import SQLite3

/// Reads QQ Music Android key database (player_process_db, an SQLite file).
enum KeyDB {
    private static let tables: [(table: String, pathCol: String, keyCol: String)] = [
        ("audio_file_ekey_table", "file_path", "ekey"),
        ("EKeyFileInfo", "filePath", "eKey"),
        ("p2p_cache_info_table", "file_id", "ekey"),
    ]

    private static func open(_ path: String) -> OpaquePointer? {
        var db: OpaquePointer?
        if sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) != SQLITE_OK {
            if db != nil { sqlite3_close(db) }
            return nil
        }
        return db
    }

    private static func tableNames(_ db: OpaquePointer) -> Set<String> {
        var names = Set<String>()
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type='table'", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let c = sqlite3_column_text(stmt, 0) {
                    names.insert(String(cString: c))
                }
            }
        }
        sqlite3_finalize(stmt)
        return names
    }

    private static func columnText(_ stmt: OpaquePointer?, _ idx: Int32) -> String? {
        guard let stmt = stmt, sqlite3_column_type(stmt, idx) != SQLITE_NULL,
              let c = sqlite3_column_text(stmt, idx) else { return nil }
        return String(cString: c)
    }

    static func list(path: String, find: String? = nil) -> [EKeyEntry] {
        guard let db = open(path) else { return [] }
        defer { sqlite3_close(db) }
        let names = tableNames(db)
        var out: [EKeyEntry] = []
        for t in tables where names.contains(t.table) {
            let sql = "SELECT \(t.pathCol), \(t.keyCol) FROM \(t.table)"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    guard let p = columnText(stmt, 0), let k = columnText(stmt, 1) else { continue }
                    let base = (p as NSString).lastPathComponent
                    if let find = find, !find.isEmpty, !base.contains(find), !p.contains(find) { continue }
                    let ek = k.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !ek.isEmpty { out.append(EKeyEntry(name: base, ekey: ek)) }
                }
            }
            sqlite3_finalize(stmt)
        }
        return out
    }

    static func resolve(path: String, candidates: [String]) -> String? {
        guard let db = open(path) else { return nil }
        defer { sqlite3_close(db) }
        let names = tableNames(db)
        let cleaned = candidates.filter { !$0.isEmpty }
        var bases: [String] = cleaned.map { ($0 as NSString).lastPathComponent }
        bases.append(contentsOf: cleaned)
        for t in tables where names.contains(t.table) {
            let sql = "SELECT \(t.pathCol), \(t.keyCol) FROM \(t.table)"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    guard let p = columnText(stmt, 0), let k = columnText(stmt, 1) else { continue }
                    let base = (p as NSString).lastPathComponent
                    var hit = cleaned.contains(base) || cleaned.contains(p)
                    if !hit {
                        for c in cleaned where c.count >= 8 {
                            if p.contains(c) { hit = true; break }
                        }
                    }
                    if hit {
                        let ek = k.trimmingCharacters(in: .whitespacesAndNewlines)
                        sqlite3_finalize(stmt)
                        return ek.isEmpty ? nil : ek
                    }
                }
            }
            sqlite3_finalize(stmt)
        }
        return nil
    }
}
