import Foundation

/// mint.json: Lua values to JSON text and back. A table with only the keys 1...n is an array,
/// other tables are objects (an empty table is an empty object); JSON null becomes nil.
enum PluginJSON {
    static func encode(_ value: LuaValue) throws -> String {
        let object = try foundation(value)
        let data = try JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    private static func foundation(_ value: LuaValue) throws -> Any {
        switch value {
        case .nil: return NSNull()
        case .bool(let b): return b
        case .number(let n):
            guard n.isFinite else { throw PluginError(message: "JSON has no infinite numbers") }
            if n == n.rounded(), abs(n) < 9e15 { return Int64(n) }
            return n
        case .string(let s): return s
        case .bytes: throw PluginError(message: "JSON strings must be UTF-8 text")
        case .function: throw PluginError(message: "functions cannot be written as JSON")
        case .table(let t):
            if t.isEmpty { return [String: Any]() }
            let list = value.list
            if list.count == t.count { return try list.map(foundation) }
            var object: [String: Any] = [:]
            for (key, v) in t {
                switch key {
                case .string(let k): object[k] = try foundation(v)
                case .index(let i): object[String(i)] = try foundation(v)
                }
            }
            return object
        }
    }

    static func decode(_ data: Data) throws -> LuaValue {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw PluginError(message: "not JSON: \(error.localizedDescription)")
        }
        return lua(object)
    }

    private static func lua(_ object: Any) -> LuaValue {
        switch object {
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return .bool(n.boolValue) }
            return .number(n.doubleValue)
        case let s as String: return .string(s)
        case let a as [Any]: return .array(a.map(lua))
        case let d as [String: Any]: return .record(d.mapValues(lua).filter { !$0.value.isNil })
        default: return .nil
        }
    }
}
