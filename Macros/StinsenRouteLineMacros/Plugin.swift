import SwiftCompilerPlugin
import SwiftSyntaxMacros

@main
struct StinsenRouteLinePlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [RouteLineEntryMacro.self]
}
