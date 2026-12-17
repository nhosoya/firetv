import Darwin

@main
enum RunProbes {
    static func main() async {
        let scenarios = Scenario.allCases
        guard scenarios.count == 7 else {
            print("Expected 7 scenarios, found \(scenarios.count)")
            exit(EXIT_FAILURE)
        }

        var passed = 0
        for scenario in scenarios {
            do {
                if try await Lab.test(scenario) {
                    passed += 1
                    print("PASS \(scenario.rawValue)")
                } else {
                    print("FAIL \(scenario.rawValue)")
                }
            } catch {
                print("ERROR \(scenario.rawValue) (\(type(of: error)))")
            }
        }
        print("\(passed)/\(scenarios.count) passed")
        if passed != scenarios.count { exit(EXIT_FAILURE) }
    }
}
