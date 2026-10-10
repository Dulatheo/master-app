import Foundation

@main
struct HTTPDebugLogTests {
    static func main() {
        let data = Data(#"{"services":[{"name":"Haircut","priceMinor":100}],"nested":[{"access_token":"SECRET","code":"654321","phone":"+77000000001","data":"PHOTO"}]}"#.utf8)
        let original = data
        let output = HTTPDebugLog.body(data)
        for value in ["SECRET", "654321", "+77000000001", "PHOTO"] { precondition(!output.contains(value)) }
        precondition(output.contains("Haircut") && output.contains("100"))
        precondition(data == original)
        precondition(!HTTPDebugLog.body(Data("<html>SECRET</html>".utf8)).contains("SECRET"))
        let url = HTTPDebugLog.url(URL(string: "https://example.com/v1/availability?day=2030-01-01&token=SECRET"))
        precondition(url.contains("2030-01-01") && !url.contains("SECRET"))
        precondition(HTTPDebugLog.body(Data(repeating: 65, count: 1_048_577)).contains("omitted"))
        print("HTTPDebugLog tests passed")
    }
}
