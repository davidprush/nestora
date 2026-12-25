// The core's names win over the ones Foundation and SwiftUI also define.
import Foundation
import NestoraCore

typealias Operation = NestoraCore.Operation
public typealias Settings = NestoraCore.Settings

/// A short name for headings; the full one is in Compare and Strategies.
func nick(_ p: Proposal) -> String {
    let full = p.label.split(separator: "(").first.map { String($0).trimmed } ?? p.label
    let usual = ["keep": "Keep", "para": "PARA", "para>chrono": "PARA by date", "@tfidf": "Clusters", "@agglomerative": "Clusters A", "@embed": "Meaning", "@date": "Events", "chrono": "By date", "type": "By type", "project": "By project", "hierarchy": "Life areas", "johnny": "Johnny.Dec", "access": "ACCESS", "flatten": "Flat"]
    if let u = usual[p.origin.isEmpty ? p.spec.key : p.origin], Methods.all.contains(where: { $0.name == full }) || Strategies.candidates.contains(where: { $0.label == p.label || $0.id == p.origin }) { return u }
    return full.count > 16 ? full.prefix(15) + "…" : full
}
