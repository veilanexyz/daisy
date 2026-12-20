import Foundation
@main struct Export {
    static func main() throws {
        let catalog: [[String:Any]] = Practice.all.map { p in
            ["id":p.id.rawValue, "title":p.title, "subtitle":p.subtitle, "guide":p.guide,
             "category":p.category.rawValue, "minutes":p.minutes, "chapter":p.chapter,
             "pauseAt":p.pauseAt ?? "", "comparison":p.comparison ?? "",
             "steps":p.steps.map { ["id":$0.id,"title":$0.title,"hint":$0.hint,"example":$0.example,"input":String(describing:$0.input)] }]
        }
        let patterns = Pattern.all.map { [$0.name,$0.meaning,$0.example] }
        let data = try JSONSerialization.data(withJSONObject:["practices":catalog,"patterns":patterns],options:[.prettyPrinted,.sortedKeys])
        print("const { practices, patterns } = " + String(decoding:data,as:UTF8.self) + ";")
    }
}
