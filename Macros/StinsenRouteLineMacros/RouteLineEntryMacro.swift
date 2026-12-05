import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// `@RouteLineEntry` on a coordinator function that opens a screen.
///
/// Body: the original body runs inside `captureRouteCall(name, args) { ... }`.
/// Peer: a static `routeLineEntry_<tail>` entry that replays the function, plus a `RouteLineArgs_<tail>`
/// struct when the function takes two or more parameters.
public struct RouteLineEntryMacro: BodyMacro, PeerMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingBodyFor declaration: some DeclSyntaxProtocol & WithOptionalCodeBlockSyntax,
        in context: some MacroExpansionContext
    ) throws -> [CodeBlockItemSyntax] {
        // A function the macro cannot record keeps its body; the peer expansion reports why.
        guard let function = declaration.as(FunctionDeclSyntax.self), let body = function.body else {
            return declaration.body.map { Array($0.statements) } ?? []
        }
        guard let signature = RouteLineEntrySignature(function), RouteLineEntrySignature.problems(of: function).isEmpty,
              !(signature.parameters.count >= 2 && isInProtocolExtension(context.lexicalContext)) else {
            return Array(body.statements)
        }

        let tryKeyword = signature.throwsError && BodyTokens.canThrow(body) ? "try " : ""
        let returnKeyword = signature.returnsValue ? "return " : ""
        let stableName = stableName(in: node).map { ", name: \($0.trimmedDescription)" } ?? ""
        return [
            """
            \(raw: returnKeyword)\(raw: tryKeyword)captureRouteCall(\(literal: signature.callName), \(raw: signature.argsExpression)\(raw: stableName)) {
                \(raw: BodyText.indented(body.statements))
            }
            """
        ]
    }

    public static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let function = declaration.as(FunctionDeclSyntax.self) else {
            context.diagnose(Diagnostic(node: Syntax(node), message: RouteLineEntryDiagnostic.notAFunction))
            return []
        }

        let problems = RouteLineEntrySignature.problems(of: function)
        for problem in problems {
            context.diagnose(Diagnostic(node: problem.node, message: problem.message))
        }
        guard problems.isEmpty, let signature = RouteLineEntrySignature(function) else { return [] }

        if signature.parameters.count >= 2, isInProtocolExtension(context.lexicalContext) {
            context.diagnose(Diagnostic(node: Syntax(function.name), message: RouteLineEntryDiagnostic.protocolExtensionArguments))
            return []
        }

        let access = signature.accessPrefix
        let stableName = stableName(in: node).map { ", name: \($0.trimmedDescription)" } ?? ""
        var peers: [DeclSyntax] = []

        if let argsType = signature.argsStructName {
            let fields = signature.parameters
                .map { "\(access)let \($0.fieldName): \($0.type.trimmedDescription)" }
                .joined(separator: "\n    ")
            peers.append(
                """
                \(raw: access)struct \(raw: argsType): Codable {
                    \(raw: fields)
                }
                """
            )
        }

        let call = "c.\(signature.baseName)(\(signature.replayArguments))"
        let replay: String
        if signature.throwsError {
            replay = "_ = try? \(call)"
        } else if signature.returnsValue {
            replay = "_ = \(call)"
        } else {
            replay = call
        }
        peers.append(
            """
            \(raw: access)static var \(raw: signature.routeName): Stinsen.RouteLineEntry {
                Stinsen.RouteLineEntry(call: \(literal: signature.callName)\(raw: stableName)) { (c: Self, a: \(raw: signature.argsType)) in
                    \(raw: replay)
                }
            }
            """
        )
        return peers
    }

    private static func stableName(in node: AttributeSyntax) -> ExprSyntax? {
        guard let arguments = node.arguments, case .argumentList(let list) = arguments else { return nil }
        return list.first { $0.label?.text == "name" }?.expression
    }

    private static func isInProtocolExtension(_ lexicalContext: [Syntax]) -> Bool {
        // A macro sees syntax only, so an extension of a protocol is known only when it says so
        // with a `where Self: ...` requirement.
        for syntax in lexicalContext {
            guard let ext = syntax.as(ExtensionDeclSyntax.self),
                  let requirements = ext.genericWhereClause?.requirements else { continue }
            for requirement in requirements {
                switch requirement.requirement {
                case .conformanceRequirement(let conformance):
                    if conformance.leftType.trimmedDescription == "Self" { return true }
                case .sameTypeRequirement(let sameType):
                    if sameType.leftType.trimmedDescription == "Self" { return true }
                default:
                    break
                }
            }
        }
        return false
    }
}

// MARK: - Signature

struct RouteLineEntrySignature {
    struct Parameter {
        let label: String
        let innerName: String
        let type: TypeSyntax

        /// The saved key: the outer label, or the inner name when the label is `_`.
        var fieldName: String {
            let name = label == "_" ? innerName : label
            return RouteLineEntrySignature.isKeyword(name) ? "`\(name)`" : name
        }
    }

    /// As written, backticks included: the replay call needs them.
    let baseName: String
    /// Without backticks, the text Swift's `#function` and a generated name use.
    let plainName: String
    let parameters: [Parameter]
    let throwsError: Bool
    let returnsValue: Bool
    let accessPrefix: String

    init?(_ function: FunctionDeclSyntax) {
        baseName = function.name.text
        plainName = function.name.identifier?.name ?? function.name.text
        throwsError = function.signature.effectSpecifiers?.throwsClause != nil
        returnsValue = function.signature.returnClause.map { !Self.isVoid($0.type) } ?? false
        accessPrefix = Self.accessPrefix(of: function)

        var parameters: [Parameter] = []
        for parameter in function.signature.parameterClause.parameters {
            let label = parameter.firstName.identifier?.name ?? parameter.firstName.text
            let innerName = parameter.secondName?.text ?? parameter.firstName.text
            parameters.append(Parameter(label: label, innerName: innerName, type: parameter.type))
        }
        self.parameters = parameters
    }

    /// Swift's `#function` text: `name(label:_:)`.
    var callName: String {
        "\(plainName)(\(parameters.map { "\($0.label):" }.joined()))"
    }

    /// `name_label_label`, with `_` kept for an unlabeled parameter.
    var tail: String {
        ([plainName] + parameters.map(\.label)).joined(separator: "_")
    }

    var routeName: String { "routeLineEntry_\(tail)" }

    var argsStructName: String? { parameters.count >= 2 ? "RouteLineArgs_\(tail)" : nil }

    var argsType: String {
        switch parameters.count {
        case 0: return "Stinsen.RouteLineNoArgs"
        case 1: return parameters[0].type.trimmedDescription
        default: return "RouteLineArgs_\(tail)"
        }
    }

    /// The expression `captureRouteCall` saves.
    var argsExpression: String {
        switch parameters.count {
        case 0: return "Stinsen.RouteLineNoArgs()"
        case 1: return parameters[0].innerName
        default:
            let fields = parameters.map { "\($0.fieldName): \($0.innerName)" }.joined(separator: ", ")
            return "RouteLineArgs_\(tail)(\(fields))"
        }
    }

    /// The call arguments of the replay closure, reading from `a`.
    var replayArguments: String {
        func argument(_ parameter: Parameter, from value: String) -> String {
            parameter.label == "_" ? value : "\(parameter.label): \(value)"
        }
        switch parameters.count {
        case 0: return ""
        case 1: return argument(parameters[0], from: "a")
        default: return parameters.map { argument($0, from: "a.\($0.fieldName)") }.joined(separator: ", ")
        }
    }

    private static func isVoid(_ type: TypeSyntax) -> Bool {
        let text = type.trimmedDescription
        return text == "Void" || text == "()"
    }

    private static func accessPrefix(of function: FunctionDeclSyntax) -> String {
        for modifier in function.modifiers {
            switch modifier.name.tokenKind {
            case .keyword(.public), .keyword(.open): return "public "
            case .keyword(.package): return "package "
            case .keyword(.fileprivate): return "fileprivate "
            case .keyword(.private): return "private "
            case .keyword(.internal): return "internal "
            default: continue
            }
        }
        return ""
    }

    /// Reserved words need backticks as a stored property name.
    private static let reservedWords: Set<String> = [
        "associatedtype", "class", "deinit", "enum", "extension", "fileprivate", "func", "import", "init",
        "inout", "internal", "let", "open", "operator", "private", "precedencegroup", "protocol", "public",
        "rethrows", "static", "struct", "subscript", "typealias", "var", "break", "case", "catch",
        "continue", "default", "defer", "do", "else", "fallthrough", "for", "guard", "if", "in", "repeat",
        "return", "throw", "switch", "where", "while", "Any", "as", "false", "is", "nil", "self", "Self",
        "super", "throws", "true", "try"
    ]

    static func isKeyword(_ name: String) -> Bool { reservedWords.contains(name) }

    // MARK: Problems

    struct Problem {
        let node: Syntax
        let message: RouteLineEntryDiagnostic
    }

    static func problems(of function: FunctionDeclSyntax) -> [Problem] {
        var found: [Problem] = []
        if let async = function.signature.effectSpecifiers?.asyncSpecifier {
            found.append(Problem(node: Syntax(async), message: .asyncFunction))
        }
        if let modifier = function.modifiers.first(where: {
            $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class)
        }) {
            found.append(Problem(node: Syntax(modifier), message: .staticFunction))
        }
        if let generics = function.genericParameterClause {
            found.append(Problem(node: Syntax(generics), message: .genericFunction))
        }
        if let clause = function.signature.effectSpecifiers?.throwsClause, clause.type != nil {
            found.append(Problem(node: Syntax(clause), message: .typedThrows))
        }
        for parameter in function.signature.parameterClause.parameters {
            let name = parameter.secondName?.text ?? parameter.firstName.text
            if parameter.ellipsis != nil {
                found.append(Problem(node: Syntax(parameter), message: .variadicParameter(name)))
            }
            if parameter.type.as(AttributedTypeSyntax.self)?.specifiers.contains(where: {
                if case .simpleTypeSpecifier(let specifier) = $0 { return specifier.specifier.tokenKind == .keyword(.inout) }
                return false
            }) == true {
                found.append(Problem(node: Syntax(parameter), message: .inoutParameter(name)))
            }
            if containsOpaqueType(Syntax(parameter.type)) {
                found.append(Problem(node: Syntax(parameter), message: .opaqueParameter(name)))
            }
            if containsFunctionType(Syntax(parameter.type)) {
                found.append(Problem(node: Syntax(parameter), message: .functionParameter(name)))
            }
        }
        return found
    }

    private static func containsOpaqueType(_ syntax: Syntax) -> Bool {
        if let some = syntax.as(SomeOrAnyTypeSyntax.self), some.someOrAnySpecifier.tokenKind == .keyword(.some) { return true }
        return syntax.children(viewMode: .sourceAccurate).contains(where: containsOpaqueType)
    }

    private static func containsFunctionType(_ syntax: Syntax) -> Bool {
        if syntax.is(FunctionTypeSyntax.self) { return true }
        return syntax.children(viewMode: .sourceAccurate).contains(where: containsFunctionType)
    }
}

// MARK: - Body helpers

private enum BodyText {
    /// The original statements without their source indentation, so the expansion does not carry
    /// the indentation they had in the function body on top of its own.
    static func indented(_ statements: CodeBlockItemListSyntax) -> String {
        let text = statements.description
        let leading = text.prefix(while: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
        let baseIndent = leading.reversed().prefix(while: { $0 == " " || $0 == "\t" }).count
        var trimmed = Substring(text).dropFirst(leading.count)
        while let last = trimmed.last, last == " " || last == "\t" || last == "\n" || last == "\r" {
            trimmed = trimmed.dropLast()
        }
        let lines = trimmed.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.enumerated().map { index, line in
            if index == 0 { return String(line) }
            var rest = line
            var removed = 0
            while removed < baseIndent, let first = rest.first, first == " " || first == "\t" {
                rest = rest.dropFirst()
                removed += 1
            }
            return rest.isEmpty ? "" : "    " + rest
        }.joined(separator: "\n")
    }
}

private enum BodyTokens {
    /// Whether the body has a `throw` or a plain `try`, so the closure handed to `captureRouteCall`
    /// throws and the call needs its own `try`. A `try` before a call that cannot throw only
    /// produces a warning, but a missing one is an error, so be generous.
    static func canThrow(_ body: CodeBlockSyntax) -> Bool {
        for token in body.tokens(viewMode: .sourceAccurate) {
            switch token.tokenKind {
            case .keyword(.throw):
                return true
            case .keyword(.try):
                let next = token.nextToken(viewMode: .sourceAccurate)
                if next?.tokenKind != .postfixQuestionMark, next?.tokenKind != .exclamationMark { return true }
            default:
                continue
            }
        }
        return false
    }
}

// MARK: - Diagnostics

enum RouteLineEntryDiagnostic: DiagnosticMessage {
    case notAFunction
    case asyncFunction
    case genericFunction
    case staticFunction
    case typedThrows
    case opaqueParameter(String)
    case variadicParameter(String)
    case inoutParameter(String)
    case functionParameter(String)
    case protocolExtensionArguments

    var message: String {
        switch self {
        case .notAFunction:
            return "@RouteLineEntry can only be applied to a function"
        case .asyncFunction:
            return "@RouteLineEntry cannot wrap an async function: captureRouteCall takes a synchronous body"
        case .genericFunction:
            return "@RouteLineEntry cannot be applied to a generic function: the replay entry cannot name its argument types"
        case .typedThrows:
            return "@RouteLineEntry cannot be applied to a function with typed throws: captureRouteCall rethrows any Error"
        case .staticFunction:
            return "@RouteLineEntry cannot be applied to a static or class function: captureRouteCall is an instance method"
        case .opaqueParameter(let name):
            return "@RouteLineEntry cannot save the parameter '\(name)': an opaque 'some' type has no name the replay entry can use"
        case .variadicParameter(let name):
            return "@RouteLineEntry cannot save the variadic parameter '\(name)': take an array instead"
        case .inoutParameter(let name):
            return "@RouteLineEntry cannot save the inout parameter '\(name)'"
        case .functionParameter(let name):
            return "@RouteLineEntry cannot save the parameter '\(name)': a function type is not Codable"
        case .protocolExtensionArguments:
            return "@RouteLineEntry cannot generate an argument struct inside a protocol extension: write captureRouteCall and a static RouteLineEntry by hand with a top-level Codable struct"
        }
    }

    var diagnosticID: MessageID {
        let id: String
        switch self {
        case .notAFunction: id = "notAFunction"
        case .asyncFunction: id = "asyncFunction"
        case .genericFunction: id = "genericFunction"
        case .staticFunction: id = "staticFunction"
        case .typedThrows: id = "typedThrows"
        case .opaqueParameter: id = "opaqueParameter"
        case .variadicParameter: id = "variadicParameter"
        case .inoutParameter: id = "inoutParameter"
        case .functionParameter: id = "functionParameter"
        case .protocolExtensionArguments: id = "protocolExtensionArguments"
        }
        return MessageID(domain: "StinsenRouteLineMacros", id: id)
    }

    var severity: DiagnosticSeverity { .error }
}
