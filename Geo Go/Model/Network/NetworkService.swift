//
//  NetworkService.swift
//  Geo Go
//
//  Created by Jaloliddin Abdullaev on 21/06/24.
//

import Foundation

import UIKit

class NetworkService {
    static let shared = NetworkService()
    
    private let cache = NSCache<NSString, UIImage>()
    private let baseUrl = "https://api.geogo.io/server/get"
    
    func sendRequest<T: Decodable>(
        url: String? = nil,
        path: String? = nil,
        params: [String: String]? = nil,
        body: Data? = nil,
        method: String = "GET",
        headers: [String: String]? = nil,
        isPrintable: Bool = false,
        completed: @escaping (Result<T, APError>) -> Void
    ) {
        
        var urlComponents = URLComponents(string: url != nil ? url! : baseUrl)
        
        if let path = path {
            urlComponents?.path += "/" + path
        }
       
        if let params = params {
            var queryItems = [URLQueryItem]()
            for (key, value) in params {
                queryItems.append(URLQueryItem(name: key, value: value))
            }
            urlComponents?.queryItems = queryItems
        }
       
        guard let url = urlComponents?.url else {
            completed(.failure(.invalidURL))
            return
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = method
        
        if let headers = headers {
            for (key, value) in headers {
                request.setValue(value, forHTTPHeaderField: key)
            }
        }
       
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        if let body = body {
            request.httpBody = body
        }
        
        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode
            Self.log(method, url, status, always: isPrintable)

            guard error == nil, let status else {
                completed(.failure(.unableToComplete))
                return
            }
            guard (200..<300).contains(status) else {
                completed(.failure(.invalidResponse))
                return
            }
            guard let data = data else {
                completed(.failure(.invalidData))
                return
            }

            do {
                let decodedResponse = try JSONDecoder().decode(T.self, from: data)
                completed(.success(decodedResponse))
            } catch {
                completed(.failure(.invalidData))
            }
        }
        
        task.resume()
    }

    struct Answer {
        /// Nil when no answer came.
        let status: Int?
        let data: Data

        var isSuccess: Bool { status.map { (200..<300).contains($0) } ?? false }
    }

    /// For requests whose answer is only a status, or that may be cancelled. `sendRequest` fails on an empty body.
    func answer(
        _ method: String,
        _ address: String,
        params: [String: String] = [:],
        headers: [String: String] = [:],
        body: Data? = nil,
        timeout: TimeInterval = 30
    ) async -> Answer {
        var components = URLComponents(string: address)
        if !params.isEmpty {
            components?.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = components?.url else { return Answer(status: nil, data: Data()) }

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }

        let result = try? await URLSession.shared.data(for: request)
        let status = (result?.1 as? HTTPURLResponse)?.statusCode
        Self.log(method, url, status, always: false)
        return Answer(status: status, data: result?.0 ?? Data())
    }

    /// Nil when there was no answer, a refusal, or one that cannot be read.
    func read<T: Decodable>(
        _ address: String,
        params: [String: String] = [:],
        headers: [String: String] = [:],
        timeout: TimeInterval = 30
    ) async -> T? {
        let answer = await answer("GET", address, params: params, headers: headers, timeout: timeout)
        guard answer.isSuccess else { return nil }
        return try? JSONDecoder().decode(T.self, from: answer.data)
    }

    /// Only which request was answered and how. Answers carry login keys, phones and addresses, so they are never logged.
    private static func log(_ method: String, _ url: URL, _ status: Int?, always: Bool) {
        #if DEBUG
        let failed = status.map { !(200..<300).contains($0) } ?? true
        guard always || failed else { return }
        print("\(method) \(url.host ?? "")\(url.path): \(status.map(String.init) ?? "no answer")")
        #endif
    }
    
    
    func downloadImage(fromURLString urlString: String, completed: @escaping (UIImage?) -> Void ) {
        
        let cacheKey = NSString(string: urlString)
        
        if let image = cache.object(forKey: cacheKey) {
            completed(image)
            return
        }
        
        guard let url = URL(string: urlString) else {
            completed(nil)
            return
        }
        
        let task = URLSession.shared.dataTask(with: URLRequest(url: url)) { data, response, error in
            
            guard let data, let image = UIImage(data: data) else {
                completed(nil)
                return
            }
            
            self.cache.setObject(image, forKey: cacheKey)
            completed(image)
        }
        
        task.resume()
    }
    
    
    
    
}
