//
//  AvisosViewModel.swift
//  resde
//

import Foundation
import Combine

struct AvisoItem: Identifiable, Decodable {
    let id: Int
    let mensaje: String
    var leido: Bool
    let fechaLeidoFormato: String?
    let createdFormato: String?

    enum CodingKeys: String, CodingKey {
        case id, mensaje, leido
        case fechaLeidoFormato = "fecha_leido_formato"
        case createdFormato = "created_formato"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        mensaje = (try? c.decode(String.self, forKey: .mensaje)) ?? ""
        // `leido` puede venir como booleano o como 0/1.
        if let b = try? c.decode(Bool.self, forKey: .leido) {
            leido = b
        } else if let n = try? c.decode(Int.self, forKey: .leido) {
            leido = n != 0
        } else {
            leido = false
        }
        fechaLeidoFormato = try? c.decodeIfPresent(String.self, forKey: .fechaLeidoFormato)
        createdFormato = try? c.decodeIfPresent(String.self, forKey: .createdFormato)
    }
}

private struct AvisosResponse: Decodable {
    let success: Bool?
    let total: Int?
    let no_leidos: Int?
    let data: [AvisoItem]?
}

@MainActor
final class AvisosViewModel: ObservableObject {
    @Published var avisos: [AvisoItem] = []
    @Published var totalNoLeidos = 0
    @Published var soloNoLeidos = false
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let baseURL = "https://resde.aseenti.com.mx/api/v1"

    private func request(_ path: String, method: String, token: String?) -> URLRequest? {
        guard let url = URL(string: "\(baseURL)/\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token ?? "")", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// GET v1/avisos?solo_no_leidos=1&per_page=50
    func cargar(authService: AuthService) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        var path = "avisos?per_page=50"
        if soloNoLeidos { path += "&solo_no_leidos=1" }
        guard let request = request(path, method: "GET", token: authService.token) else { return }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            checkTokenInvalido(response, data: data)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(status) else {
                errorMessage = mensajeDelServidor(data) ?? "No se pudieron cargar los avisos."
                return
            }
            let decoded = try JSONDecoder().decode(AvisosResponse.self, from: data)
            avisos = decoded.data ?? []
            totalNoLeidos = decoded.no_leidos ?? avisos.filter { !$0.leido }.count
            authService.avisosNoLeidos = totalNoLeidos
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            print("❌ Error al cargar avisos: \(error)")
            errorMessage = "No se pudieron cargar los avisos."
        }
    }

    /// POST v1/avisos/{id}/leer. Quita el aviso si el filtro es "No leídos"; si no, lo marca leído.
    func marcarLeido(_ aviso: AvisoItem, authService: AuthService) async {
        guard !aviso.leido,
              let request = request("avisos/\(aviso.id)/leer", method: "POST", token: authService.token) else { return }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            checkTokenInvalido(response, data: data)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(status) else { return }

            if soloNoLeidos {
                avisos.removeAll { $0.id == aviso.id }
            } else if let i = avisos.firstIndex(where: { $0.id == aviso.id }) {
                avisos[i].leido = true
            }
            totalNoLeidos = max(0, totalNoLeidos - 1)
            authService.avisosNoLeidos = totalNoLeidos
        } catch {
            print("❌ Error al marcar aviso como leído: \(error)")
        }
    }

    /// POST v1/avisos/leer-todos. Devuelve true si el servidor lo aceptó.
    func marcarTodos(authService: AuthService) async -> Bool {
        guard let request = request("avisos/leer-todos", method: "POST", token: authService.token) else { return false }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            checkTokenInvalido(response, data: data)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(status) else {
                errorMessage = mensajeDelServidor(data) ?? "No se pudieron marcar los avisos."
                return false
            }
            await cargar(authService: authService)
            return true
        } catch {
            print("❌ Error al marcar todos los avisos: \(error)")
            errorMessage = "No se pudieron marcar los avisos."
            return false
        }
    }
}
