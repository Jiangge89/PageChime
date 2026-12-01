import UIKit

/// The bookshelf: each photographed book as a JSON file (its pages' text and
/// sound plan) and a small cover picture, in Application Support. Nothing
/// here leaves the phone, unless the parent signs in: then `ShelfSync` keeps
/// a copy on the PageChime server (`onChange` tells it what changed).
final class BookStore {
    enum Change: Equatable {
        case saved(UUID)
        case deleted(UUID)
    }

    /// Told about every book saved or deleted on this phone (not about books
    /// restored from the cloud shelf).
    var onChange: ((Change) -> Void)?

    static let shared = BookStore(directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Books", isDirectory: true))

    private let directory: URL
    private let fileManager = FileManager.default
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    init(directory: URL) {
        self.directory = directory
    }

    /// Most recently read first.
    func all() -> [StoredBook] {
        let files = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(StoredBook.self, from: Data(contentsOf: $0)) }
            .sorted { $0.lastUsed > $1.lastUsed }
    }

    func book(_ id: UUID) -> StoredBook? {
        try? decoder.decode(StoredBook.self, from: Data(contentsOf: url(id, "json")))
    }

    func save(_ book: StoredBook) {
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try encoder.encode(book).write(to: url(book.id, "json"), options: [.atomic, .completeFileProtection])
            onChange?(.saved(book.id))
        } catch {
            print("BookStore: couldn't save \(book.id): \(error)")
        }
    }

    /// When the book was last read, on this phone only: reading isn't a
    /// change for the cloud shelf (an upload just for it could overwrite a
    /// family member's newer edit of the book).
    func markRead(_ id: UUID, at date: Date) {
        guard var book = book(id) else { return }
        book.lastReadAt = date
        write(book)
    }

    /// Saves a book without telling the cloud shelf (it came from there, merged).
    func write(_ book: StoredBook) {
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try encoder.encode(book).write(to: url(book.id, "json"), options: [.atomic, .completeFileProtection])
        } catch {
            print("BookStore: couldn't write \(book.id): \(error)")
        }
    }

    func saveCover(_ jpeg: Data, for id: UUID) {
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try? jpeg.write(to: url(id, "jpg"), options: [.atomic, .completeFileProtection])
        onChange?(.saved(id))
    }

    func cover(for id: UUID) -> UIImage? {
        UIImage(contentsOfFile: url(id, "jpg").path)
    }

    func delete(_ id: UUID) {
        remove(id)
        onChange?(.deleted(id))
    }

    // MARK: - For the cloud shelf

    /// The book as stored, to upload.
    func data(of id: UUID) -> Data? {
        try? Data(contentsOf: url(id, "json"))
    }

    func coverData(for id: UUID) -> Data? {
        try? Data(contentsOf: url(id, "jpg"))
    }

    /// When the book was last saved on this phone.
    func modifiedAt(_ id: UUID) -> Date? {
        (try? fileManager.attributesOfItem(atPath: url(id, "json").path))?[.modificationDate] as? Date
    }

    /// Puts a book from the cloud shelf on this phone. False if it can't be read.
    @discardableResult
    func restore(json: Data, cover: Data?) -> Bool {
        guard var book = try? decoder.decode(StoredBook.self, from: json) else { return false }
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            // When it was last read here stays (reading doesn't sync).
            if let local = self.book(book.id)?.lastReadAt, local > (book.lastReadAt ?? .distantPast) {
                book.lastReadAt = local
                try encoder.encode(book).write(to: url(book.id, "json"), options: [.atomic, .completeFileProtection])
            } else {
                try json.write(to: url(book.id, "json"), options: [.atomic, .completeFileProtection])
            }
            if let cover { try cover.write(to: url(book.id, "jpg"), options: [.atomic, .completeFileProtection]) }
            return true
        } catch {
            print("BookStore: couldn't restore \(book.id): \(error)")
            return false
        }
    }

    /// Removes a book deleted on another device.
    func remove(_ id: UUID) {
        try? fileManager.removeItem(at: url(id, "json"))
        try? fileManager.removeItem(at: url(id, "jpg"))
    }

    /// Everything, for a UI test's clean start.
    func removeAll() {
        try? fileManager.removeItem(at: directory)
    }

    private func url(_ id: UUID, _ ext: String) -> URL {
        directory.appendingPathComponent("\(id.uuidString).\(ext)")
    }

    /// A small cover for the shelf: long edge 240 pixels.
    static func coverThumbnail(from image: UIImage) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, 240 / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }.jpegData(compressionQuality: 0.7)
    }
}
