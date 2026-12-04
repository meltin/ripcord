import Foundation

/// Arithmetic with + - * / % ^ and parentheses.
public enum Calculator {
  /// Nil unless the whole input is one valid expression containing a binary operator,
  /// so plain numbers and app names never show a result.
  public static func evaluate(_ input: String) -> Double? {
    // Japanese IMEs often type full-width digits and operators.
    let halfWidth = input.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? input
    var parser = Parser(Array(halfWidth.filter { !$0.isWhitespace }))
    guard let value = parser.expression(), parser.isAtEnd, parser.sawBinaryOperator,
      value.isFinite
    else { return nil }
    return value
  }

  public static func format(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...10)).grouping(.never))
  }

  /// What the calculation is, by the operator applied last, as Raycast tags it ("Sum" for
  /// 180+20); nil when it can't tell.
  public static func operation(_ input: String) -> String? {
    let halfWidth = input.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? input
    var parser = Parser(Array(halfWidth.filter { !$0.isWhitespace }))
    guard parser.expression() != nil, parser.isAtEnd else { return nil }
    return switch parser.outermost {
    case "+": "Sum"
    case "-": "Difference"
    case "*", "×": "Product"
    case "/", "÷": "Quotient"
    case "%": "Remainder"
    case "^": "Power"
    default: nil
    }
  }

  /// The dollars in "$17" or "$17*3"; nil for anything else, as "$HOME".
  public static func dollars(_ input: String) -> Double? {
    let halfWidth = input.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? input
    let characters = Array(halfWidth.filter { !$0.isWhitespace })
    guard characters.first == "$" else { return nil }
    var parser = Parser(Array(characters.dropFirst()))
    guard let value = parser.expression(), parser.isAtEnd, value.isFinite else { return nil }
    return value
  }

  /// One US dollar in other currencies, as Coinbase's `exchange-rates?currency=USD` answers,
  /// and when they were fetched.
  public struct DollarRates: Equatable, Sendable {
    public let rates: [String: Double]
    public let fetched: Date

    public init(rates: [String: Double], fetched: Date) {
      self.rates = rates
      self.fetched = fetched
    }

    /// Coinbase's answer, whose rates are strings: `{"data": {"rates": {"JPY": "160.9"}}}`.
    public init?(coinbase data: Data, fetched: Date) {
      struct Answer: Decodable {
        struct Body: Decodable { let rates: [String: String] }
        let data: Body
      }
      guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
      self.init(rates: answer.data.rates.compactMapValues(Double.init), fetched: fetched)
    }
  }

  /// "$17" in `currency`, as Raycast's "¥2,738"; nil when it isn't a dollar amount, the
  /// currency is the dollar or the rates lack it.
  public static func convert(_ input: String, to currency: String, at rates: DollarRates)
    -> String?
  {
    guard currency != "USD", let rate = rates.rates[currency], let amount = dollars(input)
    else { return nil }
    // en_US, as the rest of the panel: ja_JP would write a full-width ￥.
    return (amount * rate).formatted(
      .currency(code: currency).locale(Locale(identifier: "en_US")))
  }

  /// One dollar's worth, as "$1 = ¥160.94": to the cent, which the yen's own format drops.
  public static func rate(to currency: String, at rates: DollarRates) -> String? {
    rates.rates[currency].map {
      "$1 = "
        + $0.formatted(
          .currency(code: currency).precision(.fractionLength(2))
            .locale(Locale(identifier: "en_US")))
    }
  }

  /// "Updated less than a minute ago", as Raycast notes the rates' age.
  public static func updated(_ rates: DollarRates, now: Date = .now) -> String {
    let age = now.timeIntervalSince(rates.fetched)
    guard age >= 60 else { return "Updated less than a minute ago" }
    let formatter = RelativeDateTimeFormatter()
    formatter.locale = Locale(identifier: "en_US")
    formatter.unitsStyle = .full
    return "Updated " + formatter.localizedString(fromTimeInterval: -age)
  }

  /// The answer in English words, as Raycast writes it under the answer ("Two Hundred").
  public static func words(_ value: Double) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .spellOut
    formatter.locale = Locale(identifier: "en_US")
    return (formatter.string(from: NSNumber(value: value)) ?? "").capitalized
  }
}

private struct Parser {
  let characters: [Character]
  var position = 0
  var sawBinaryOperator = false
  /// Parentheses open at the current position, so only operators outside them name the whole.
  var depth = 0
  /// The operator applied last outside any parentheses: + or - beats * / %, which beat ^.
  var outermost: Character?

  init(_ characters: [Character]) { self.characters = characters }

  var isAtEnd: Bool { position == characters.count }

  // expression := term (("+" | "-") term)*
  mutating func expression() -> Double? {
    guard var value = term() else { return nil }
    while let op = consume(oneOf: "+-") {
      if depth == 0 { outermost = op }
      guard let rhs = term() else { return nil }
      value = op == "+" ? value + rhs : value - rhs
    }
    return value
  }

  // term := unary (("*" | "/" | "%") unary)*
  mutating func term() -> Double? {
    guard var value = unary() else { return nil }
    while let op = consume(oneOf: "*/%×÷") {
      if depth == 0, outermost.map({ !"+-".contains($0) }) ?? true { outermost = op }
      guard let rhs = unary() else { return nil }
      switch op {
      case "*", "×": value *= rhs
      case "/", "÷": value /= rhs
      default: value = value.truncatingRemainder(dividingBy: rhs)
      }
    }
    return value
  }

  // unary := ("-" | "+") unary | power, so -2^2 is -(2^2).
  mutating func unary() -> Double? {
    if let sign = consume(oneOf: "+-") {
      return unary().map { sign == "-" ? -$0 : $0 }
    }
    return power()
  }

  // power := primary ("^" unary)?, right-associative.
  mutating func power() -> Double? {
    guard let base = primary() else { return nil }
    guard consume(oneOf: "^") != nil else { return base }
    if depth == 0, outermost == nil { outermost = "^" }
    return unary().map { Foundation.pow(base, $0) }
  }

  // primary := number | "(" expression ")"
  mutating func primary() -> Double? {
    if consume(oneOf: "(") != nil {
      depth += 1
      defer { depth -= 1 }
      guard let value = expression(), consume(oneOf: ")") != nil else { return nil }
      return value
    }
    let start = position
    while position < characters.count, characters[position].isASCII,
      characters[position].isNumber || characters[position] == "."
    {
      position += 1
    }
    return Double(String(characters[start..<position]))
  }

  private mutating func consume(oneOf candidates: String) -> Character? {
    guard position < characters.count, candidates.contains(characters[position]) else {
      return nil
    }
    let character = characters[position]
    // A sign right after an operator or "(" is unary; everything else here is binary.
    if position > 0, !"+-*/%^(×÷".contains(characters[position - 1]), "+-*/%^×÷".contains(character)
    {
      sawBinaryOperator = true
    }
    position += 1
    return character
  }
}
