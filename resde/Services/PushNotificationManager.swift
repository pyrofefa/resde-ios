//
//  PushNotificationManager.swift
//  resde
//

import UIKit
import UserNotifications

extension Notification.Name {
    /// Se publica cuando el usuario toca una notificación push (abre el Historial de accesos, como Android).
    static let abrirHistorialAccesos = Notification.Name("abrirHistorialAccesos")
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

    /// Hay una notificación tocada que aún no se mostró (app abierta en frío desde la notificación).
    @MainActor var abrirHistorialPendiente = false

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
        return [.banner, .list, .sound]
    }

    /// Al tocar la notificación abre el Historial de accesos.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        await MainActor.run {
            guard habilitado else { return }
            abrirHistorialPendiente = true
            NotificationCenter.default.post(name: .abrirHistorialAccesos, object: nil)
        }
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
