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
