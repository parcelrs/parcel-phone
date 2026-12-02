// Suggestions for the composer, the same heuristics as the Mac's (src/suggest.rs in Parcel): what to say next
// from the agent's last reply, and the rest of what is being typed from earlier prompts and the conversation.
import Foundation

enum Suggest {
    /// Whether most recent prompts carry Turkish letters.
    static func prefersTurkish(_ history: [String]) -> Bool {
        let recent = Array(history.prefix(20))
        guard !recent.isEmpty else { return false }
        let tr = recent.filter { $0.contains(where: { "çğıöşüÇĞİÖŞÜ".contains($0) }) }.count
        return tr * 2 >= recent.count
    }

    /// The likely next prompts after `reply` (at most four).
    static func nextSteps(_ reply: String, turkish: Bool) -> [String] {
        let t = reply.lowercased()
        let tail = String(t.suffix(400))
        func has(_ words: [String], _ s: String) -> Bool { words.contains { s.contains($0) } }
        func pick(_ en: String, _ tr: String) -> String { turkish ? tr : en }
        var out: [String] = []
        let asks = tail.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") || has(["should i", "shall i", "want me to", "would you like", "do you want", "ister misin", "yapayım mı", "edeyim mi", "mı?", "mi?"], tail)
        if asks { out += [pick("Yes, go ahead", "Evet, devam et"), pick("No", "Hayır")] }
        if has(["error", "failed", "failing", "doesn't compile", "panicked", "exception", "hata", "başarısız", "derlenmiyor"], tail) { out.append(pick("Fix it", "Düzelt")) }
        if has(["done", "updated", "added", "fixed", "implemented", "created", "changed", "tamam", "eklendi", "düzeltildi", "güncellendi", "hazır", "bitti"], tail) {
            if !has(["test result: ok", "all tests pass", "tests pass", "testler geçti"], t) { out.append(pick("Run the tests", "Testleri çalıştır")) }
            out += [pick("Commit and push", "Commit'le ve pushla"), pick("Review your changes", "Değişiklikleri gözden geçir")]
        }
        if out.isEmpty && !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out = [pick("Continue", "Devam et"), pick("Explain", "Açıkla")] }
        var seen = Set<String>()
        return Array(out.filter { seen.insert($0).inserted }.prefix(4))
    }

    /// The rest of `typed`: an earlier prompt that starts the same way (history is newest first), else the rest of
    /// the word being typed, from the most frequent matching word around.
    static func complete(_ typed: String, history: [String], vocab: [String]) -> String? {
        guard typed.trimmingCharacters(in: .whitespaces).count >= 2, !typed.hasPrefix("/"), !typed.hasSuffix("\n") else { return nil }
        let low = typed.lowercased()
        if low.trimmingCharacters(in: .whitespaces).count >= 4, let p = history.first(where: { $0.count > typed.count && $0.lowercased().hasPrefix(low) }) {
            return String(p.dropFirst(typed.count))
        }
        guard let lastChar = typed.last, !lastChar.isWhitespace else { return nil }
        let word = String(typed.split(whereSeparator: { $0.isWhitespace || "\"'`(".contains($0) }).last ?? "")
        guard word.count >= 2 else { return nil }
        let wl = word.lowercased()
        var counts: [String: Int] = [:]
        for text in vocab + history {
            for raw in text.split(whereSeparator: { $0.isWhitespace || "\"'`(),;:".contains($0) }) {
                let w = String(raw).trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))
                if w.count > word.count + 1, w.count >= 4, w.lowercased().hasPrefix(wl) { counts[w, default: 0] += 1 }
            }
        }
        guard let best = counts.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key.count > $1.key.count })?.key else { return nil }
        return String(best.dropFirst(word.count))
    }
}
