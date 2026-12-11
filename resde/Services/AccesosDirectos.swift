//
//  AccesosDirectos.swift
//  resde
//
//  Quick Actions del ícono (`UIApplicationShortcutItem`): "Abrir pluma" con la ubicación
//  activa y una acción por cada otra ubicación. Se sincronizan con la sesión y se eliminan
//  al cerrar sesión o al perder `acceso.open`.
//

import UIKit
import AppIntents

extension Notification.Name {
    /// Se tocó un Quick Action: HomeView abre la pluma.
    static let abrirPlumaAtajo = Notification.Name("abrirPlumaAtajo")
}

enum AccesosDirectos {
    static let tipoAccion = "mx.aseenti.resde.abrirPluma"
    /// iOS muestra como máximo 4 acciones rápidas.
    private static let maximoAcciones = 4

    /// Hay un Quick Action sin procesar; se consume una sola vez.
    static var hayPendiente = false
    /// Ubicación de la acción tocada (nil = ubicación activa).
    static var ubicacionPendiente: String?

    /// Reconstruye las acciones según sesión, permiso `acceso.open`, ubicación activa y ubicaciones.
    static func sincronizar(autenticado: Bool, usuario: AuthData?, ubicacionActivaId: String?) {
        guard autenticado, let usuario, usuario.permissions.contains("acceso.open"),
              !usuario.ubicaciones.isEmpty else {
            UIApplication.shared.shortcutItems = []
            return
        }

        let ordenadas = usuario.ubicaciones.sorted { $0.key < $1.key }
        let activaId = ubicacionActivaId.flatMap { usuario.ubicaciones[$0] != nil ? $0 : nil } ?? ordenadas[0].key
        let activaNombre = usuario.ubicaciones[activaId] ?? ""

        var acciones: [UIApplicationShortcutItem] = [
            UIApplicationShortcutItem(
                type: tipoAccion,
                localizedTitle: "Abrir pluma",
                localizedSubtitle: activaNombre,
                icon: UIApplicationShortcutIcon(systemImageName: "lock.open.fill"),
                userInfo: ["ubicacion_id": activaId as NSString]
            )
        ]
        for (id, nombre) in ordenadas where id != activaId {
            acciones.append(UIApplicationShortcutItem(
                type: tipoAccion,
                localizedTitle: "Abrir pluma: \(nombre)",
                localizedSubtitle: nil,
                icon: UIApplicationShortcutIcon(systemImageName: "building.2.fill"),
                userInfo: ["ubicacion_id": id as NSString]
            ))
        }
        UIApplication.shared.shortcutItems = Array(acciones.prefix(maximoAcciones))
        // Refresca las ubicaciones sugeridas de Siri / Atajos.
        ResdeShortcuts.updateAppShortcutParameters()
    }

    /// Registra la acción tocada y avisa a HomeView.
    @discardableResult
    static func recibir(_ item: UIApplicationShortcutItem) -> Bool {
        guard item.type == tipoAccion else { return false }
        ubicacionPendiente = item.userInfo?["ubicacion_id"] as? String
        hayPendiente = true
        NotificationCenter.default.post(name: .abrirPlumaAtajo, object: nil)
        return true
    }
}

/// Recibe los Quick Actions con la escena activa (app en segundo plano) y en arranque en frío.
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let item = connectionOptions.shortcutItem {
            AccesosDirectos.recibir(item)
        }
    }

    func windowScene(
        _ windowScene: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(AccesosDirectos.recibir(shortcutItem))
    }
}
