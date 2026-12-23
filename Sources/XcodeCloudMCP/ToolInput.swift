import Foundation

/// Implements the JSON Schema subset present in the published 0.8.0 input catalog.
struct ToolInput {
    let schema: JSON
    /// Normalizes selectors before validating the published input contract.
    func checked(_ input: JSON) throws -> JSON {
        var input = input
        for key in [
            "scheme", "branch", "expectedSourceRef", "expectedSourceCommitSha", "sourceCommitSha", "workflowId",
            "buildRunId", "sourceBranchOrTagId", "pullRequestId", "appId",
        ] {
            if let text = input[key].text { input[key] = .string(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        guard matches(input, schema) else {
            throw Failure("Input validation error. Check required fields, types and allowed values.")
        }
        return input
    }

    /// Recursively checks unions, required fields and bounded scalar and array constraints.
    private func matches(_ value: JSON, _ rule: JSON) -> Bool {
        if case .array(let alternatives) = rule["anyOf"] {
            return alternatives.contains { matches(value, $0) }
        }
        if case .array(let choices) = rule["type"] {
            return choices.contains { matches(value, rule.merging(["type": $0])) }
        }
        if case .array(let allowed) = rule["enum"], !allowed.contains(value) { return false }
        if let expected = rule.fields["const"], value != expected { return false }
        switch (rule["type"].text, value) {
        case ("object", .object(let fields)):
            let properties = rule["properties"].fields
            for key in rule["required"].items.compactMap(\.text) where fields[key] == nil { return false }
            for (key, child) in fields {
                if let property = properties[key] {
                    guard matches(child, property) else { return false }
                } else if rule["additionalProperties"] == false {
                    return false
                }
            }
            return true
        case ("string", .string(let text)):
            if let minimum = rule["minLength"].number, Double(text.count) < minimum { return false }
            if let pattern = rule["pattern"].text {
                let options: String.CompareOptions =
                    pattern.contains("0-9a-f") ? [.regularExpression, .caseInsensitive] : .regularExpression
                return text.range(of: pattern, options: options) != nil
            }
            return true
        case ("array", .array(let items)):
            let count = Double(items.count)
            return count >= (rule["minItems"].number ?? 0) && count <= (rule["maxItems"].number ?? .infinity)
                && items.allSatisfy { matches($0, rule["items"]) }
        case ("boolean", .bool), ("null", .null): return true
        case ("integer", .int), ("number", .int), ("number", .decimal):
            guard let number = value.number else { return false }
            return number >= (rule["minimum"].number ?? -.infinity)
                && number > (rule["exclusiveMinimum"].number ?? -.infinity)
                && number <= (rule["maximum"].number ?? .infinity)
        default: return false
        }
    }
}
