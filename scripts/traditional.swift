// Simplified Chinese UI text → Traditional, for the zh-Hant translations in
// Localizable.xcstrings (scripts/copy-to-catalog.py). Reads a JSON array of
// strings on stdin and writes the converted array.
//
// Characters are converted by ICU (Hans-Hant); words are first swapped for
// the ones used in Taiwan and Hong Kong (设置 is 設定 there, not 設置).
// Translations can be corrected by hand in the catalog afterwards; the
// script never overwrites one that exists.
import Foundation

/// Mainland word → Taiwan/Hong Kong word, longest first when applied.
let words: [String: String] = [
    "设置": "設定",
    "屏幕": "螢幕",
    "网络": "網路",
    "联网": "連網",
    "连不上": "連不上",
    "默认": "預設",
    "信息": "訊息",
    "视频": "影片",
    "文件": "檔案",
    "账号": "帳號",
    "用户": "使用者",
    "服务器": "伺服器",
    "哈希": "雜湊",
    "调试日志": "除錯記錄",
    "日志": "記錄",
    "实时": "即時",
    "识别": "辨識",
    "支持": "支援",
    "质量": "品質",
    "软件": "軟體",
    "程序": "程式",
    "数据": "資料",
    "登录": "登入",
    "菜单": "選單",
    "缓存": "快取",
    "“": "「",
    "”": "」",
    "‘": "『",
    "’": "』",
]

let toTraditional = StringTransform(rawValue: "Hans-Hant")
let ordered = words.keys.sorted { $0.count > $1.count }

func convert(_ text: String) -> String {
    var result = text
    for word in ordered { result = result.replacingOccurrences(of: word, with: words[word]!) }
    return result.applyingTransform(toTraditional, reverse: false) ?? result
}

let input = FileHandle.standardInput.readDataToEndOfFile()
let texts = try JSONDecoder().decode([String].self, from: input)
let output = try JSONEncoder().encode(texts.map(convert))
FileHandle.standardOutput.write(output)
