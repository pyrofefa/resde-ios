//
//  AuthService.swift
//  resde
//

import Foundation
import Combine

class AuthService: ObservableObject {
    @Published var isAuthenticated = false
    @Published var user: AuthData?
    @Published var token: String?
    @Published var errorMessage: String?
    @Published var isLoading = false

    /// Avisos sin leer (badge de la campana del Home).
    @Published var avisosNoLeidos = 0

    @Published var carouselData: CarouselData = CarouselData()
    @Published var isLoadingCarousel = false

    // MARK: - Ubicación seleccionada (compartida por toda la app, como en Android)

    private static let ubicacionSeleccionadaDefaultsKey = "ubicacionSeleccionadaKey"
    @Published private(set) var ubicacionSeleccionadaKey: String? =
        UserDefaults.standard.string(forKey: "ubicacionSeleccionadaKey")

    /// Ubicación activa: la elegida si sigue siendo válida; si no, la primera (ordenada por id).
    var ubicacionActualKey: String? {
        guard let ubicaciones = user?.ubicaciones, !ubicaciones.isEmpty else { return nil }
        if let elegida = ubicacionSeleccionadaKey, ubicaciones[elegida] != nil { return elegida }
        return ubicaciones.keys.sorted().first
    }

    var ubicacionActualId: Int? { ubicacionActualKey.flatMap { Int($0) } }

    // MARK: - Permisos (estrictos: `is_super_admin` NO otorga bypass en la app móvil)

    func tienePermiso(_ permiso: String) -> Bool {
        user?.permissions.contains(permiso) ?? false
    }

    /// Push habilitado para el residencial (`push_habilitado` de login y /v1/me).
    var pushHabilitado: Bool { user?.pushHabilitado ?? false }

    var puedeAbrirPluma: Bool { tienePermiso("acceso.open") }
    var puedeGenerarCodigo: Bool { tienePermiso("acceso.create") }
    var puedeVerResumen: Bool { tienePermiso("reporte.resumen") }

    var ubicacionActualNombre: String? {
        ubicacionActualKey.flatMap { user?.ubicaciones[$0] }
    }

    func seleccionarUbicacion(_ key: String) {
        guard user?.ubicaciones[key] != nil else { return }
        ubicacionSeleccionadaKey = key
        UserDefaults.standard.set(key, forKey: Self.ubicacionSeleccionadaDefaultsKey)
    }

    /// True solo en la primera carga (sin datos todavía), para mostrar el indicador con el logo.
    var cargandoDatosHome: Bool {
        isLoadingCarousel && carouselData.estadoAdeudos == nil
    }

    private let baseURL = "https://resde.aseenti.com.mx/api/v1"

    init(mockData: Bool = false) {
        if mockData {
            setupMockData()
        }
    }

    private func setupMockData() {
        self.token = "mock_token_123456"
        self.user = AuthData(
            id: 1,
            first_name: "Juan",
            last_name: "Pérez",
            residencial_id: 1,
            residencial: "Residencial San Juan",
            logo: "logoApp",
            is_super_admin: false,
            ubicaciones: [
                "1": "Juan Rulfo #11",
                "2": "Calle Principal #100",
                "3": "Avenida Central #50"
            ],
            roles: ["resident"],
            permissions: [
                "pago.create",
                "cuentasv.manage",
                "evento.manage",
                "queja.manage",
                "reporte.view",
                "vehiculos.manage",
                "mascotas.manage",
                "censo.manage",
                "tarjetas.manage"
            ]
        )
        self.isAuthenticated = true
    }

    func login(email: String, password: String) async {
        await MainActor.run {
            self.isLoading = true
            self.errorMessage = nil
        }

        let loginRequest = LoginRequest(email: email, password: password)

        guard let url = URL(string: "\(baseURL)/login") else {
            await MainActor.run {
                self.errorMessage = "URL inválida"
                self.isLoading = false
            }
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        var responseData: Data?

        do {
            request.httpBody = loginRequest.cuerpoFormulario

            let (data, response) = try await URLSession.shared.data(for: request)
            responseData = data

            guard let httpResponse = response as? HTTPURLResponse else {
                await MainActor.run {
                    self.errorMessage = "Respuesta inválida del servidor"
                }
                return
            }

            switch httpResponse.statusCode {
            case 200...299:
                let decoder = JSONDecoder()
                let authResponse = try decoder.decode(AuthResponse.self, from: data)

                await MainActor.run {
                    self.isAuthenticated = true
                    self.user = authResponse.data
                    self.token = authResponse.accessToken
                    self.errorMessage = nil
                    self.isLoading = false
                    saveToken(authResponse.accessToken)
                    UserDefaults.standard.set(try? JSONEncoder().encode(authResponse.data), forKey: "currentUser")
                }

                // Push: solo si el residencial lo habilita. Task independiente: no se cancela al salir del Login.
                Task { @MainActor in
                    if authResponse.data.pushHabilitado {
                        await PushNotificationManager.shared.sincronizar(forzar: true)
                    } else {
                        PushNotificationManager.shared.olvidarTokenRegistrado()
                    }
                }

            default:
                // `msj` o `message` del servidor; sin texto: "Credenciales incorrectas." (o error de servidor en 5xx).
                let mensaje = mensajeDelServidor(data)
                    ?? (httpResponse.statusCode >= 500 ? "Error del servidor. Intenta más tarde." : "Credenciales incorrectas.")
                await MainActor.run {
                    self.errorMessage = mensaje
                    self.isLoading = false
                }
            }

        } catch let error as DecodingError {
            let responseString = responseData.map { String(data: $0, encoding: .utf8) ?? "No readable" } ?? "No data"
            print("❌ Decoding Error: \(error)")
            print("📝 Response: \(responseString)")
            await MainActor.run {
                self.errorMessage = "Error al procesar la respuesta del servidor"
                self.isLoading = false
            }
        } catch {
            print("❌ Connection Error: \(error)")
            await MainActor.run {
                self.errorMessage = "Error de conexión: \(error.localizedDescription)"
                self.isLoading = false
            }
        }
    }

    /// Cierre de sesión manual o forzado por el backend: primero da de baja el token push
    /// (necesita el Bearer, con timeout corto) y después limpia la sesión.
    @MainActor
    func cerrarSesion() async {
        await PushNotificationManager.shared.desactivarToken()
        logout()
    }

    /// GET v1/avisos/no-leidos: actualiza el contador del badge de avisos.
    func refrescarAvisosNoLeidos() async {
        guard isAuthenticated, let token = token,
              let url = URL(string: "\(baseURL)/avisos/no-leidos") else { return }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            checkTokenInvalido(response, data: data)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) else { return }

            func entero(_ valor: Any?) -> Int? {
                switch valor {
                case let n as NSNumber: return n.intValue
                case let s as String: return Int(s)
                default: return nil
                }
            }
            // Tolerante con la forma de la respuesta: { no_leidos } o { data: { no_leidos } } o { data: N }.
            var conteo: Int?
            if let dict = json as? [String: Any] {
                let claves = ["no_leidos", "total_no_leidos", "count", "total"]
                conteo = claves.compactMap { entero(dict[$0]) }.first
                if conteo == nil, let anidado = dict["data"] as? [String: Any] {
                    conteo = claves.compactMap { entero(anidado[$0]) }.first
                }
                if conteo == nil { conteo = entero(dict["data"]) }
            }
            if let conteo {
                await MainActor.run { self.avisosNoLeidos = max(0, conteo) }
            }
        } catch {
            print("❌ Error al consultar avisos no leídos: \(error)")
        }
    }

    func logout() {
        avisosNoLeidos = 0
        UserDefaults.standard.removeObject(forKey: PushNotificationManager.fcmTokenRegistradoKey)
        isAuthenticated = false
        user = nil
        token = nil
        errorMessage = nil
        deleteToken()
        ubicacionSeleccionadaKey = nil
        UserDefaults.standard.removeObject(forKey: Self.ubicacionSeleccionadaDefaultsKey)
        UserDefaults.standard.removeObject(forKey: "currentUser")
    }

    private func saveToken(_ token: String) {
        let keychain = KeychainHelper()
        keychain.save(token, forKey: "authToken")
    }

    private func deleteToken() {
        let keychain = KeychainHelper()
        keychain.delete(key: "authToken")
    }

    func loadTokenFromKeychain() {
        let keychain = KeychainHelper()
        if let token = keychain.get(key: "authToken") {
            self.token = token
            self.isAuthenticated = true

            if let userData = UserDefaults.standard.data(forKey: "currentUser"),
               let user = try? JSONDecoder().decode(AuthData.self, from: userData) {
                self.user = user
            }
        }
    }

    func loadCarouselDataInParallel(ubicacionId: String) async {
        // Sin permiso de resumen, Android no pide estos datos ni muestra los bloques.
        guard puedeVerResumen else {
            await MainActor.run { self.isLoadingCarousel = false }
            return
        }
        await MainActor.run { self.isLoadingCarousel = true }
        async let estadoAdeudos = fetchCarouselData(endpoint: "ubicaciones/estado-adeudos", params: ["ubicacion_id": ubicacionId])
        async let censo = fetchCarouselData(endpoint: "ubicaciones/censo", params: ["ubicacion_id": ubicacionId])
        async let mascotas = fetchCarouselData(endpoint: "ubicaciones/mascotas", params: ["ubicacion_id": ubicacionId])
        async let vehiculos = fetchCarouselData(endpoint: "ubicaciones/vehiculos", params: ["ubicacion_id": ubicacionId])
        async let tarjetas = fetchCarouselData(endpoint: "ubicaciones/tarjetas", params: ["ubicacion_id": ubicacionId])
        async let eventos = fetchCarouselData(endpoint: "ubicaciones/eventos-activos-pagados", params: ["ubicacion_id": ubicacionId])

        let (estadoAdeudosData, censoData, mascotasData, vehiculosData, tarjetasData, eventosData) = await (estadoAdeudos, censo, mascotas, vehiculos, tarjetas, eventos)

        if let estadoAdeudosData = estadoAdeudosData, let str = String(data: estadoAdeudosData, encoding: .utf8) {
            print("💳 ESTADO ADEUDOS: \(str)")
        }
        if let censoData = censoData, let censoStr = String(data: censoData, encoding: .utf8) {
            print("📊 CENSO: \(censoStr)")
        }
        if let mascotasData = mascotasData, let mascotasStr = String(data: mascotasData, encoding: .utf8) {
            print("🐾 MASCOTAS: \(mascotasStr)")
        }
        if let vehiculosData = vehiculosData, let vehiculosStr = String(data: vehiculosData, encoding: .utf8) {
            print("🚗 VEHÍCULOS: \(vehiculosStr)")
        }
        if let tarjetasData = tarjetasData, let tarjetasStr = String(data: tarjetasData, encoding: .utf8) {
            print("🎫 TARJETAS: \(tarjetasStr)")
        }
        if let eventosData = eventosData, let eventosStr = String(data: eventosData, encoding: .utf8) {
            print("📅 EVENTOS: \(eventosStr)")
        }

        await MainActor.run {
            self.carouselData = CarouselData(
                estadoAdeudos: parseCarouselResponse(estadoAdeudosData, type: EstadoAdeudosResponse.self),
                censo: parseCarouselResponse(censoData, type: CensoResponse.self),
                mascotas: parseCarouselResponse(mascotasData, type: CarouselMascotasResponse.self),
                vehiculos: parseCarouselResponse(vehiculosData, type: CarouselVehiculosResponse.self),
                tarjetas: parseCarouselResponse(tarjetasData, type: TarjetasResponse.self),
                eventos: parseCarouselResponse(eventosData, type: EventosResponse.self)
            )
            self.isLoadingCarousel = false
        }
    }

    private func parseCarouselResponse<T: Decodable>(_ data: Data?, type: T.Type) -> T? {
        guard let data = data else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    func fetchCarouselData(endpoint: String, params: [String: String]) async -> Data? {
        guard let url = buildURL(endpoint: endpoint, params: params) else { return nil }

        var request = URLRequest(url: url)
        print("🌐 URL: \(url.absoluteString)")
        print("🔑 Token: \(self.token ?? "NIL")")

        if let token = self.token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            print("✅ Authorization header set")
        } else {
            print("❌ No token available")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            checkTokenInvalido(response, data: data)
            if let httpResponse = response as? HTTPURLResponse {
                print("📊 Status code: \(httpResponse.statusCode)")
            }
            return data
        } catch {
            print("Error fetching \(endpoint): \(error)")
            return nil
        }
    }

    /// Revalida la sesión contra /api/v1/me: cierra sesión si el servidor la rechaza
    /// (usuario desactivado, residencial sin permiso, token inválido), y sincroniza
    /// permisos/roles/ubicaciones si cambiaron desde el último login.
    ///
    /// - Parameter silencioso: true en el pull-to-refresh; aplica los cambios pero no
    ///   muestra la hoja "Actualización de Permisos".
    func validarSesionActiva(silencioso: Bool = false) async {
        guard isAuthenticated, let token = token, let url = URL(string: "\(baseURL)/me") else { return }

        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let decoded = try? JSONDecoder().decode(MeResponse.self, from: data)

            // 401: sesión expirada o iniciada en otro dispositivo.
            if statusCode == 401 {
                let mensaje = mensajeDelServidor(data) ?? mensajeSesionExpirada
                await MainActor.run {
                    NotificationCenter.default.post(name: .tokenInvalido, object: nil, userInfo: ["mensaje": mensaje])
                }
                return
            }

            // 403 (rol_no_permitido / sin_permiso / desactivado) o success == false:
            // el backend revocó el acceso a la app.
            if statusCode == 403 || decoded?.success == false {
                let mensaje = mensajeDelServidor(data) ?? "La residencial no tiene permiso de uso de la app."
                await MainActor.run {
                    NotificationCenter.default.post(
                        name: .tokenInvalido, object: nil,
                        userInfo: ["mensaje": mensaje, "revocado": true]
                    )
                }
                return
            }

            guard statusCode == 200, let userData = decoded?.data, let actual = self.user else { return }

            let nuevosPermissions = userData.permissions ?? actual.permissions
            let nuevosRoles = userData.roles ?? actual.roles
            let nuevasUbicaciones = userData.ubicaciones ?? actual.ubicaciones
            // Se conserva solo por compatibilidad JSON; no se usa para decidir permisos.
            let nuevoSuperAdmin = userData.is_super_admin ?? actual.is_super_admin

            let nuevoPush = userData.push_habilitado ?? actual.pushHabilitado
            let pushAnterior = actual.pushHabilitado

            let huboCambios = Set(nuevosPermissions) != Set(actual.permissions)
                || Set(nuevosRoles) != Set(actual.roles)
                || nuevasUbicaciones != actual.ubicaciones

            // Cambio de `push_habilitado`: se sincroniza en silencio (sin hoja de permisos).
            if nuevoPush != pushAnterior {
                var conPush = actual
                conPush.push_habilitado = nuevoPush
                await MainActor.run {
                    self.user = conPush
                    UserDefaults.standard.set(try? JSONEncoder().encode(conPush), forKey: "currentUser")
                }
            }
            await sincronizarPush(nuevo: nuevoPush, anterior: pushAnterior)

            guard huboCambios, let actual = self.user else { return }

            let actualizado = AuthData(
                id: userData.id,
                first_name: userData.first_name ?? actual.first_name,
                last_name: userData.last_name ?? actual.last_name,
                residencial_id: userData.residencial_id ?? actual.residencial_id,
                residencial: userData.residencial ?? actual.residencial,
                logo: userData.logo ?? actual.logo,
                is_super_admin: nuevoSuperAdmin,
                ubicaciones: nuevasUbicaciones,
                roles: nuevosRoles,
                permissions: nuevosPermissions,
                push_habilitado: nuevoPush
            )

            await MainActor.run {
                self.user = actualizado
                UserDefaults.standard.set(try? JSONEncoder().encode(actualizado), forKey: "currentUser")
                NotificationCenter.default.post(
                    name: .permisosActualizados,
                    object: nil,
                    userInfo: ["mostrarAviso": !silencioso]
                )
            }
        } catch {
            print("❌ Error validando sesión: \(error)")
        }
    }

    /// Aplica a APNs/backend el estado de `push_habilitado` recibido en /v1/me.
    private func sincronizarPush(nuevo: Bool, anterior: Bool) async {
        if nuevo {
            // false → true: pide permiso y fuerza el registro; si ya era true, solo registra si falta.
            await PushNotificationManager.shared.sincronizar(forzar: !anterior)
        } else if anterior || PushNotificationManager.shared.hayTokenRegistrado {
            await PushNotificationManager.shared.desactivarToken()
        }
    }

    private func buildURL(endpoint: String, params: [String: String]) -> URL? {
        var components = URLComponents(string: "\(baseURL)/\(endpoint)")
        components?.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        return components?.url
    }
}

extension Notification.Name {
    /// Se dispara cuando cualquier llamada a la API responde 401 (token inválido/expirado).
    /// El userInfo puede incluir "mensaje": String con el motivo exacto del servidor.
    static let tokenInvalido = Notification.Name("TokenInvalido")
    /// Se dispara cuando /api/v1/me detecta que los permisos, roles o ubicaciones del
    /// usuario cambiaron desde el último login.
    static let permisosActualizados = Notification.Name("PermisosActualizados")
}

struct MeResponseData: Codable {
    let id: Int
    let first_name: String?
    let last_name: String?
    let residencial_id: Int?
    let residencial: String?
    let logo: String?
    let is_super_admin: Bool?
    let ubicaciones: [String: String]?
    let roles: [String]?
    let permissions: [String]?
    let push_habilitado: Bool?
}

struct MeResponse: Codable {
    let success: Bool?
    let code: Int?
    let status: String?
    let message: String?
    let data: MeResponseData?
}

/// Revisa la respuesta de una llamada a la API; si es 401, notifica para que la sesión se cierre.
/// Debe llamarse justo después de cada `URLSession.shared.data(for:)` que use el Bearer token.
func checkTokenInvalido(_ response: URLResponse?, data: Data? = nil) {
    guard let httpResponse = response as? HTTPURLResponse else { return }

    // Algunos endpoints responden 401/419 en JSON; otros, cuando el token es
    // inválido, terminan redirigiendo (302 → 200) a la página HTML de login
    // en vez de devolver un error de API. Detectamos ambos casos.
    let redirigioALogin = httpResponse.url?.path.contains("/login") == true
    let statusInvalido = httpResponse.statusCode == 401 || httpResponse.statusCode == 419

    // 403 del middleware `app.mobile`: el backend revocó el acceso a la app
    // (rol no permitido, sin permiso o usuario desactivado). Cierra sesión con su mensaje.
    // Otros 403 (permiso de módulo o ubicación) NO cierran sesión: los muestra cada pantalla.
    if httpResponse.statusCode == 403, let statusRevocado = statusDeSesionRevocada(data) {
        print("🔒 Acceso revocado (\(statusRevocado)) — cerrando sesión")
        let mensaje = mensajeDelServidor(data) ?? "No cuentas con permisos para acceder a la aplicación."
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: .tokenInvalido, object: nil,
                userInfo: ["mensaje": mensaje, "revocado": true]
            )
        }
        return
    }

    if statusInvalido || redirigioALogin {
        print("🔒 Token inválido/expirado (\(httpResponse.statusCode)\(redirigioALogin ? ", redirigido a /login" : "")) — cerrando sesión")
        // Mensaje del servidor (`message` o `msj`); si no hay, el texto oficial de sesión expirada.
        let mensaje = (statusInvalido ? mensajeDelServidor(data) : nil)
            ?? mensajeSesionExpirada
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .tokenInvalido, object: nil, userInfo: ["mensaje": mensaje])
        }
    }
}

let mensajeSesionExpirada = "Su sesión ha expirado o fue iniciada en otro dispositivo."

/// `status` del cuerpo cuando el backend revoca el acceso a la app; nil si no es uno de ellos.
func statusDeSesionRevocada(_ data: Data?) -> String? {
    guard let data,
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let status = json["status"] as? String,
          ["rol_no_permitido", "sin_permiso", "desactivado"].contains(status) else { return nil }
    return status
}

/// Extrae `msj` o `message` de un cuerpo JSON de error (nil si no hay texto útil).
func mensajeDelServidor(_ data: Data?) -> String? {
    guard let data,
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    for clave in ["message", "msj"] {
        if let texto = (json[clave] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !texto.isEmpty {
            return texto
        }
    }
    return nil
}

private enum AnyCodable: Codable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case null

    var value: Any {
        switch self {
        case .string(let str): return str
        case .int(let num): return num
        case .double(let num): return num
        case .bool(let bool): return bool
        case .null: return NSNull()
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()

        if container.decodeNil() {
            self = .null
        } else if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
        } else if let int = try? container.decode(Int.self) {
            self = .int(int)
        } else if let double = try? container.decode(Double.self) {
            self = .double(double)
        } else if let string = try? container.decode(String.self) {
            self = .string(string)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unable to decode value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()

        switch self {
        case .string(let str): try container.encode(str)
        case .int(let num): try container.encode(num)
        case .double(let num): try container.encode(num)
        case .bool(let bool): try container.encode(bool)
        case .null: try container.encodeNil()
        }
    }
}
