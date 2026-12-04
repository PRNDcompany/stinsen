import SwiftCompilerPlugin
import SwiftSyntaxMacros

@main
struct StinsenRecordPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [RecordMacro.self]
}
