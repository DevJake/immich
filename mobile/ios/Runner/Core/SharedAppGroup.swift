enum SharedAppGroup {
  static func usable(declared: String, resigned: [String], hasContainer: (String) -> Bool) -> String? {
    let renamed = resigned.filter { $0.hasPrefix(declared) }.sorted { $0.count < $1.count }
    return ([declared] + renamed).first(where: hasContainer)
  }
}
