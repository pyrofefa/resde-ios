//
//  AbrirPlumaService.swift
//  resde
//
//  Apertura de pluma sin interfaz (Siri / Atajos / Quick Actions). Valida sesión, permiso
//  `acceso.open` e internet antes de llamar `POST v1/pluma/abrir` (paridad con Android 1.1.0).
//

import Foundation

struct ResultadoApertura {
    let exito: Bool
    let mensaje: String
}

struct UbicacionResuelta {
    let id: String
    let nombre: String
}

enum AbrirPlumaService {
    private static let ubicacionSeleccionadaKey = "ubicacionSeleccionadaKey"

    // MARK: - Sesión guardada

    /// Sesión persistida (token en Keychain y usuario en UserDefaults), sin depender de la UI.
    static func sesionGuardada() -> (token: String, usuario: AuthData)? {
        guard let token = KeychainHelper().get(key: "authToken"), !token.isEmpty,
              let datos = UserDefaults.standard.data(forKey: "currentUser"),
              let usuario = try? JSONDecoder().decode(AuthData.self, from: datos) else { return nil }
        return (token, usuario)
    }

    /// Ubicación activa: la elegida si sigue siendo válida; si no, la primera por id.
    static func ubicacionActiva(_ usuario: AuthData) -> UbicacionResuelta? {
        let elegida = UserDefaults.standard.string(forKey: ubicacionSeleccionadaKey)
        if let elegida, let nombre = usuario.ubicaciones[elegida] {
            return UbicacionResuelta(id: elegida, nombre: nombre)
        }
        guard let primera = usuario.ubicaciones.keys.sorted().first,
              let nombre = usuario.ubicaciones[primera] else { return nil }
        return UbicacionResuelta(id: primera, nombre: nombre)
    }

    // MARK: - Resolución de ubicación

    /// Sin acentos, sin `#`, en minúsculas y con espacios colapsados: "Juan Rulfo #6" → "juan rulfo 6".
    nonisolated static func normalizar(_ texto: String) -> String {
        texto.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es_MX"))
            .replacingOccurrences(of: "#", with: " ")
            .lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .joined(separator: " ")
    }

    /// `ubicacion_id` explícito → coincidencia normalizada por calle y número → ubicación activa.
    static func resolverUbicacion(id: String?, texto: String?, usuario: AuthData) -> UbicacionResuelta? {
        if let id, let nombre = usuario.ubicaciones[id] {
            return UbicacionResuelta(id: id, nombre: nombre)
        }
        if let texto {
            let buscado = normalizar(texto)
            if !buscado.isEmpty {
                let candidatas = usuario.ubicaciones.sorted { $0.key < $1.key }
                if let exacta = candidatas.first(where: { normalizar($0.value) == buscado })
                    ?? candidatas.first(where: { normalizar($0.value).contains(buscado) || buscado.contains(normalizar($0.value)) }) {
                    return UbicacionResuelta(id: exacta.key, nombre: exacta.value)
                }
            }
        }
        return ubicacionActiva(usuario)
    }

    // MARK: - Apertura

    static func abrir(ubicacionId: String? = nil, texto: String? = nil) async -> ResultadoApertura {
        guard let sesion = sesionGuardada() else {
            return ResultadoApertura(exito: false, mensaje: "Inicia sesión en RESDE para abrir la pluma.")
        }
        guard sesion.usuario.permissions.contains("acceso.open") else {
            return ResultadoApertura(exito: false, mensaje: "No cuentas con permiso para abrir la pluma.")
        }
        guard let ubicacion = resolverUbicacion(id: ubicacionId, texto: texto, usuario: sesion.usuario),
              let idNumerico = Int(ubicacion.id) else {
            return ResultadoApertura(exito: false, mensaje: "Selecciona una ubicación válida en RESDE.")
        }
        guard await Conectividad.hayInternet() else {
            return ResultadoApertura(exito: false, mensaje: "No cuentas con conexión a internet en este momento.")
        }

        var request = URLRequest(url: URL(string: "https://resde.aseenti.com.mx/api/v1/pluma/abrir")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(sesion.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let parametros: [String: Any] = [
            "ubicacion_id": idNumerico,
            "dispositivo": PushNotificationManager.modeloDispositivo(),
            "ip_address": Conectividad.direccionIPLocal()
        ]

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: parametros)
            let (data, response) = try await URLSession.shared.data(for: request)
            let codigo = (response as? HTTPURLResponse)?.statusCode ?? 0
            let decodificada = try? JSONDecoder().decode(AperturaPlumaResponse.self, from: data)
            let estadoServidor = decodificada?.status?.lowercased()
            let exitoso = (200..<300).contains(codigo)
                && (estadoServidor == nil || estadoServidor == "success" || estadoServidor == "ok")

            if exitoso {
                let varias = sesion.usuario.ubicaciones.count > 1
                return ResultadoApertura(exito: true, mensaje: varias ? "Pluma abierta en \(ubicacion.nombre)." : "Pluma abierta.")
            }
            if codigo == 401 {
                return ResultadoApertura(exito: false, mensaje: "Tu sesión expiró. Inicia sesión en RESDE.")
            }
            // Motivo exacto del backend (por ejemplo 422 PAGO_PENDIENTE).
            let motivo = mensajeDeErrores(data) ?? decodificada?.message
            return ResultadoApertura(exito: false, mensaje: motivo?.isEmpty == false ? motivo! : "No fue posible abrir la pluma. Inténtalo de nuevo.")
        } catch {
            return ResultadoApertura(exito: false, mensaje: "Error de conexión o servidor al intentar abrir la pluma.")
        }
    }
}
