//
//  PushNotificationManager.swift
//  resde
//

import UIKit
import UserNotifications

extension Notification.Name {
    /// Se publica cuando el usuario toca una notificación push; el Home la enruta según `data.tipo`.
    static let abrirNotificacion = Notification.Name("abrirNotificacion")
    /// Llegó un push de tipo `aviso` con la app en primer plano (refresca el badge de Avisos).
    static let avisoRecibido = Notification.Name("avisoRecibido")
}

/// Destino de una notificación tocada: `data.tipo` y, opcional, `data.ubicacion_id`.
struct RutaNotificacion {
    let tipo: String
    let ubicacionId: String?
}

/// Pide permiso de notificaciones, registra el dispositivo en APNs y manda el token al backend
/// (`POST /devices/token`, el mismo endpoint que usa Android con `plataforma: "android"`).
final class PushNotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = PushNotificationManager()

    private weak var authService: AuthService?
    private var deviceToken: String?
    private var enviando = false
    /// El próximo envío ignora el "ya registrado" (login o push_habilitado false → true).
    private var forzarProximoEnvio = false

    /// Último token registrado con éxito en el backend (equivale a `fcmTokenRegistrado` de Android).
    /// Evita registros duplicados y sirve para dar de baja el dispositivo. Se borra al cerrar sesión.
    nonisolated static let fcmTokenRegistradoKey = "fcmTokenRegistrado"
    private var fcmTokenRegistrado: String? {
        get { UserDefaults.standard.string(forKey: Self.fcmTokenRegistradoKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.fcmTokenRegistradoKey) }
    }

    var hayTokenRegistrado: Bool { fcmTokenRegistrado != nil }

    /// Notificación tocada que aún no se enrutó (app abierta en frío desde la notificación).
    /// El Home la consume una sola vez, así no se reprocesa ni duplica pantallas.
    @MainActor var rutaPendiente: RutaNotificacion?

    private override init() { super.init() }

    @MainActor
    func configurar(_ authService: AuthService) {
        self.authService = authService
    }

    /// Solo con sesión activa y `push_habilitado == true`; si no, todo push se ignora.
    @MainActor
    var habilitado: Bool {
        guard let authService else { return false }
        return authService.isAuthenticated && authService.token != nil && authService.pushHabilitado
    }

    // MARK: - Permiso y registro en APNs

    /// Pide permiso (si falta), registra en APNs y envía el token al backend.
    /// - Parameter forzar: vuelve a registrar aunque el token ya figure como registrado.
    @MainActor
    func sincronizar(forzar: Bool) async {
        guard habilitado else { return }
        if forzar { forzarProximoEnvio = true }
        await solicitarPermisoYRegistrar()
        // Si el token de APNs ya se conoce, se envía ahora; si no, llegará en `recibioToken`.
        if deviceToken != nil { await enviarTokenAlServidor() }
    }

    @MainActor
    private func solicitarPermisoYRegistrar() async {
        guard habilitado else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()

        switch settings.authorizationStatus {
        case .notDetermined:
            let concedido = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            if concedido { UIApplication.shared.registerForRemoteNotifications() }
        case .authorized, .provisional, .ephemeral:
            UIApplication.shared.registerForRemoteNotifications()
        default:
            break // El usuario las desactivó en Ajustes.
        }
    }

    @MainActor
    func recibioToken(_ data: Data) {
        deviceToken = data.map { String(format: "%02x", $0) }.joined()
        guard habilitado else { return }
        Task { await enviarTokenAlServidor() }
    }

    // MARK: - Registro en el backend (POST v1/devices/token)

    @MainActor
    private func enviarTokenAlServidor() async {
        guard habilitado, !enviando,
              let authToken = authService?.token,
              let deviceToken else { return }

        // Mismo token ya registrado y sin forzar: no se repite la llamada.
        if !forzarProximoEnvio && fcmTokenRegistrado == deviceToken { return }

        guard let url = URL(string: "https://resde.aseenti.com.mx/api/v1/devices/token") else { return }

        enviando = true
        defer { enviando = false }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let body: [String: Any] = [
            "token": deviceToken,
            "plataforma": "ios",
            "modelo_dispositivo": Self.modeloDispositivo(),
            "app_version": version
        ]

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, response) = try await URLSession.shared.data(for: request)
            checkTokenInvalido(response, data: data)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            print("🔔 devices/token Status: \(status)")

            // Éxito: 2xx y `success` no es false.
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            if (200...299).contains(status), (json?["success"] as? Bool) != false {
                fcmTokenRegistrado = deviceToken
                forzarProximoEnvio = false
            }
        } catch {
            print("❌ Error registrando token push: \(error)")
        }
    }

    // MARK: - Baja en el backend (DELETE v1/devices/token)

    /// Da de baja el dispositivo. Debe llamarse ANTES de limpiar la sesión (necesita el Bearer)
    /// y con timeout corto para no bloquear el cierre de sesión si falla la red.
    @MainActor
    func desactivarToken() async {
        let token = fcmTokenRegistrado ?? deviceToken
        defer { fcmTokenRegistrado = nil }

        guard let token,
              let authToken = authService?.token,
              let url = URL(string: "https://resde.aseenti.com.mx/api/v1/devices/token") else { return }

        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.timeoutInterval = 3.5
        request.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: ["token": token])
            let (_, response) = try await URLSession.shared.data(for: request)
            print("🔕 DELETE devices/token Status: \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        } catch {
            print("⚠️ No se pudo dar de baja el token push: \(error.localizedDescription)")
        }
    }

    /// Login con `push_habilitado == false`: no queda ningún token registrado.
    @MainActor
    func olvidarTokenRegistrado() {
        fcmTokenRegistrado = nil
    }

    static func modeloDispositivo() -> String {
        var info = utsname()
        uname(&info)
        let identificador = withUnsafePointer(to: &info.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
        return "Apple \(identificador)"
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// Con la app abierta, igualmente muestra el aviso.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // Sin sesión o con push deshabilitado, la notificación se ignora.
        guard await MainActor.run(body: { self.habilitado }) else { return [] }
        // Con la app abierta, un aviso nuevo refresca de inmediato el badge de Avisos.
        if Self.datos(de: notification.request.content.userInfo).tipo == "aviso" {
            await MainActor.run { NotificationCenter.default.post(name: .avisoRecibido, object: nil) }
        }
        return [.banner, .list, .sound]
    }

    /// Al tocar la notificación abre el Historial de accesos.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let datos = Self.datos(de: response.notification.request.content.userInfo)
        guard !datos.tipo.isEmpty else { return }
        // No se filtra por sesión aquí: en arranque en frío la sesión aún se está restaurando.
        // El Home valida sesión, push_habilitado y permisos antes de abrir el módulo.
        await MainActor.run {
            rutaPendiente = RutaNotificacion(tipo: datos.tipo, ubicacionId: datos.ubicacionId)
            NotificationCenter.default.post(name: .abrirNotificacion, object: nil)
        }
    }

    /// Extrae `tipo` y `ubicacion_id` del payload (en la raíz o dentro de `data`; texto o número).
    nonisolated static func datos(de userInfo: [AnyHashable: Any]) -> (tipo: String, ubicacionId: String?) {
        func texto(_ valor: Any?) -> String? {
            switch valor {
            case let s as String: return s.isEmpty ? nil : s
            case let n as NSNumber: return n.stringValue
            default: return nil
            }
        }
        let anidado = userInfo["data"] as? [AnyHashable: Any]
        let tipo = texto(userInfo["tipo"]) ?? texto(anidado?["tipo"]) ?? ""
        let ubicacion = texto(userInfo["ubicacion_id"]) ?? texto(anidado?["ubicacion_id"])
        return (tipo, ubicacion)
    }
}

// MARK: - AppDelegate (necesario para recibir el token de APNs en SwiftUI)

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = PushNotificationManager.shared
        return true
    }

    /// Registra el delegado de escena que recibe los Quick Actions del ícono.
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuracion = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuracion.delegateClass = SceneDelegate.self
        return configuracion
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Task { @MainActor in
            PushNotificationManager.shared.recibioToken(deviceToken)
        }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        print("❌ No se pudo registrar en APNs: \(error.localizedDescription)")
    }
}
