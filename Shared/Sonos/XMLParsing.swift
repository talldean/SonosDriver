import Foundation

/// Collects the text of every leaf element, keyed by its local name (prefix stripped).
/// Good enough for SOAP responses, where each output argument is a unique leaf.
final class XMLValues: NSObject, XMLParserDelegate {
    private var values: [String: String] = [:]
    private var text = ""

    static func parse(_ xml: String) -> [String: String] {
        let delegate = XMLValues()
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = delegate
        parser.parse()
        return delegate.values
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if values[local] == nil { values[local] = text }
        text = ""
    }
}

/// One <item> or <container> from a DIDL-Lite document.
struct DIDLItem {
    var id: String = ""
    var parentID: String = ""
    var title: String = ""
    var creator: String?
    var album: String?
    var albumArtURI: String?
    var uri: String?
    var resMD: String?
    var description: String?
    var upnpClass: String?
    var streamContent: String?
    /// The <desc> account token, e.g. "SA_RINCON72711_X_#Svc72711-0-Token" (service 284).
    var desc: String?
}

/// Parses DIDL-Lite (favorites, track metadata) into items.
final class DIDLParser: NSObject, XMLParserDelegate {
    private var items: [DIDLItem] = []
    private var current: DIDLItem?
    private var text = ""

    static func parse(_ xml: String) -> [DIDLItem] {
        guard !xml.isEmpty else { return [] }
        let delegate = DIDLParser()
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = delegate
        parser.parse()
        return delegate.items
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if elementName == "item" || elementName == "container" {
            current = DIDLItem(id: attributeDict["id"] ?? "", parentID: attributeDict["parentID"] ?? "")
        }
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        defer { text = "" }
        if elementName == "item" || elementName == "container" {
            if let current { items.append(current) }
            current = nil
            return
        }
        guard current != nil else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "dc:title": current?.title = value
        case "dc:creator": current?.creator = value
        case "upnp:album": current?.album = value
        case "upnp:albumArtURI": if current?.albumArtURI == nil { current?.albumArtURI = value }
        case "res": current?.uri = value
        case "r:resMD": current?.resMD = value
        case "r:description": current?.description = value
        case "upnp:class": current?.upnpClass = value
        case "r:streamContent": current?.streamContent = value
        case "desc": current?.desc = value
        default: break
        }
    }
}

/// Parses ZoneGroupTopology's ZoneGroupState into groups and members.
final class ZoneGroupParser: NSObject, XMLParserDelegate {
    struct RawMember { let uuid: String; let name: String; let host: String; let invisible: Bool }
    struct RawGroup { let id: String; let coordinator: String; var members: [RawMember] }

    private var groups: [RawGroup] = []

    static func parse(_ xml: String) -> [RawGroup] {
        let delegate = ZoneGroupParser()
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = delegate
        parser.parse()
        return delegate.groups
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes a: [String: String] = [:]) {
        switch elementName {
        case "ZoneGroup":
            groups.append(RawGroup(id: a["ID"] ?? UUID().uuidString, coordinator: a["Coordinator"] ?? "", members: []))
        case "ZoneGroupMember":
            guard !groups.isEmpty, let uuid = a["UUID"], let location = a["Location"],
                  let host = URL(string: location)?.host else { return }
            let member = RawMember(uuid: uuid, name: a["ZoneName"] ?? "Speaker", host: host,
                                   invisible: a["Invisible"] == "1")
            groups[groups.count - 1].members.append(member)
        default:
            break
        }
    }
}
