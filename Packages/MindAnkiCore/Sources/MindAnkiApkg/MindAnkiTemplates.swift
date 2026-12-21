import Foundation

/// The two note types embedded in every exported `.apkg`.
public struct AnkiNoteTypeTemplate: Sendable, Hashable {
    public var name: String
    public var type: AnkiSchema.ModelType
    public var fields: [String]
    /// Index of the field used as `sfld` / `csum` source.
    public var sortFieldIndex: Int
    public var templateName: String
    public var questionFormat: String
    public var answerFormat: String
    public var css: String
}

public enum MindAnkiTemplates {
    public struct MissingTemplate: Error, CustomStringConvertible {
        public let name: String
        public var description: String { "Missing bundled Anki template \(name)" }
    }

    /// `MindAnki Basic` — fields: Front, Back, Breadcrumb.
    public static func basic() throws -> AnkiNoteTypeTemplate {
        AnkiNoteTypeTemplate(
            name: "MindAnki Basic",
            type: .standard,
            fields: ["Front", "Back", "Breadcrumb"],
            sortFieldIndex: 0,
            templateName: "Card 1",
            questionFormat: try load("basic_front.html"),
            answerFormat: try load("basic_back.html"),
            css: try load("mindanki.css")
        )
    }

    /// `MindAnki Cloze` — fields: Text, Extra, Breadcrumb.
    public static func cloze() throws -> AnkiNoteTypeTemplate {
        AnkiNoteTypeTemplate(
            name: "MindAnki Cloze",
            type: .cloze,
            fields: ["Text", "Extra", "Breadcrumb"],
            sortFieldIndex: 0,
            templateName: "Cloze",
            questionFormat: try load("cloze_front.html"),
            answerFormat: try load("cloze_back.html"),
            css: try load("mindanki.css")
        )
    }

    static func load(_ file: String) throws -> String {
        let name = (file as NSString).deletingPathExtension
        let ext = (file as NSString).pathExtension
        guard let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Templates") else {
            throw MissingTemplate(name: file)
        }
        return try String(contentsOf: url, encoding: .utf8)
    }
}
