//
//  TagTranslationUtil.swift
//  ehviewer apple
//
//  Android `util/TagTranslationUtil.java`: the Chinese name of a `namespace:tag` string, used
//  for saved bookmark names (BookmarksDraw), subscribed tags (UserTag.getName) and the tag
//  dialog's title (GalleryListSceneDialog). The namespace is translated through the database's
//  `n:<namespace>` rows, the tag through the namespace's short prefix (`f:`, `a:`… or none for
//  misc), as the iOS database keys both forms like Android's.
//

import Foundation
import EhSettings

nonisolated enum TagTranslationUtil {
    /// `String.split(":")` in Java: trailing empty strings are dropped.
    static func javaSplitColon(_ text: String) -> [String] {
        var parts = text.components(separatedBy: ":")
        while parts.count > 1, parts.last?.isEmpty == true { parts.removeLast() }
        if parts == [""] { return [""] }
        return parts
    }

    /// getTagCN(String[] tags, ehTags): `<namespace>:<tag>` with whichever half the database
    /// translates; anything that is not exactly two parts is returned joined as it was.
    static func tagCN(_ name: String, lookup: (String) -> String? = EhTagDatabase.shared.getTranslation) -> String {
        let tags = javaSplitColon(name)
        guard tags.count == 2 else { return name }
        let namespace = EhTagDatabase.prefixToNamespace(tags[0] + ":") ?? tags[0]
        let group = lookup("n:" + namespace)
        let tag = lookup(translationPrefix(tags[0]) + tags[1])
        return "\(group ?? tags[0]):\(tag ?? tags[1])"
    }

    /// translationPrefix: the short prefix for a full namespace (`location`) or a short one (`loc`).
    private static func translationPrefix(_ namespaceOrPrefix: String) -> String {
        if EhTagDatabase.prefixToNamespace(namespaceOrPrefix + ":") != nil { return namespaceOrPrefix + ":" }
        return EhTagDatabase.namespaceToPrefix(namespaceOrPrefix) ?? ""
    }

    /// BookmarksDraw.onCreate and UserTag.getName: with tag translation on, a name of exactly
    /// two `:` parts shows as getTagCN's Chinese name; any other name shows as it is.
    static func displayName(_ name: String, translates: Bool,
                            lookup: (String) -> String? = EhTagDatabase.shared.getTranslation) -> String {
        guard translates, javaSplitColon(name).count == 2 else { return name }
        return tagCN(name, lookup: lookup)
    }
}
