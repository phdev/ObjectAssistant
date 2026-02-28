import Foundation
import UIKit

struct LlamaAPIClient {

    private let apiKey: String
    private let endpoint = URL(string: "https://router.huggingface.co/v1/chat/completions")!
    private let model = "meta-llama/Llama-4-Maverick-17B-128E-Instruct"

    init() {
        guard let url = Bundle.main.url(forResource: "Secrets", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let key = dict["HuggingFaceAPIKey"] as? String,
              key != "YOUR_API_KEY_HERE" else {
            apiKey = ""
            return
        }
        apiKey = key
    }

    func describeImage(_ image: UIImage) async throws -> String {
        guard !apiKey.isEmpty else {
            return fallbackDescription()
        }

        guard let jpegData = image.jpegData(compressionQuality: 0.8) else {
            return fallbackDescription()
        }

        let base64String = jpegData.base64EncodedString()
        let dataURL = "data:image/jpeg;base64,\(base64String)"

        let body: [String: Any] = [
            "model": model,
            "messages": [
                [
                    "role": "system",
                    "content": "You are a knowledgeable museum guide. When shown an image of an object, identify what it is and provide a 3-4 sentence description covering what the object is, its history or origin, and one interesting fact. Be concise and engaging."
                ],
                [
                    "role": "user",
                    "content": [
                        ["type": "text", "text": "What is this object? Please identify and describe it."],
                        ["type": "image_url", "image_url": ["url": dataURL]]
                    ]
                ]
            ]
        ]

        let jsonData = try JSONSerialization.data(withJSONObject: body)

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = jsonData
        request.timeoutInterval = 30

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            return fallbackDescription()
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let firstChoice = choices.first,
              let message = firstChoice["message"] as? [String: Any],
              let content = message["content"] as? String else {
            return fallbackDescription()
        }

        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func fallbackDescription() -> String {
        "I wasn't able to identify this object at this time. Please check your network connection and API key, then try again."
    }
}
