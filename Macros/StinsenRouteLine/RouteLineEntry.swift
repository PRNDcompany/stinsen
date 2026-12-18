import Stinsen

/// Saves a coordinator function that opens a screen, so the screen can be restored by name.
///
/// The function body is wrapped in `captureRouteCall`, and a static `routeLineEntry_<name>` entry is
/// generated beside the function. List that entry in the coordinator's `routeLineEntries`.
/// Pass `name:` for an app-owned stable screen name; the generated call marker and entry
/// both use it, so renaming the Swift function does not change the saved identifier.
/// A macro on a protocol extension cannot generate its replay argument type inside that
/// extension. Register those routes with `captureRouteCall` and a hand-written entry.
///
/// ```swift
/// @RouteLineEntry
/// func routeToFilter(type: FilterType, meta: Meta) {
///     route(to: \.filter, FilterInput(type: type, meta: meta))
/// }
///
/// var routeLineEntries: [RouteLineEntry] {
///     [Self.routeLineEntry_routeToFilter_type_meta]
/// }
/// ```
///
/// Saved input: no parameter saves `RouteLineNoArgs`, one parameter saves its value as is, and
/// two or more save a generated `RouteLineArgs_<name>` struct keyed by the argument labels
/// (the inner name when the label is `_`). Every parameter type must be `Codable`.
///
/// - A `_` label makes the inner name the JSON key.
/// - Overloads that differ only by parameter type, or names whose tails overlap (`a_b(c:)` and `a(b:c:)`), generate the same peer names and fail to compile: change a label to tell them apart.
/// - Do not put it on a function that takes a token or personal data: the arguments are saved as they are.
///
/// Encoding contract: the input is encoded with a default `JSONEncoder` and decoded with a default
/// `JSONDecoder`. There is no key conversion, and `Date` and `Data` use the default strategies.
@attached(body)
@attached(peer, names: arbitrary)
public macro RouteLineEntry(name: String? = nil) = #externalMacro(module: "StinsenRouteLineMacros", type: "RouteLineEntryMacro")
