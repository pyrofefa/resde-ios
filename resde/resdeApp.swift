//
//  resdeApp.swift
//  resde
//
//  Created by Siafeson on 25/08/26.
//

import SwiftUI
import CoreData

@main
struct resdeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    let persistenceController = PersistenceController.shared

    @StateObject private var authService = AuthService(mockData: false)
    @Environment(\.scenePhase) private var scenePhase
    @State private var validacionPeriodicaTask: Task<Void, Never>?

    /// Cambia cuando hay que reconstruir los Quick Actions: sesión, permiso, ubicación activa o ubicaciones.
    private var firmaAccesosDirectos: String {
        let ubicaciones = (authService.user?.ubicaciones ?? [:]).sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        return "\(authService.isAuthenticated)|\(authService.tienePermiso("acceso.open"))|\(authService.ubicacionActualKey ?? "")|\(ubicaciones)"
    }

    private func sincronizarAccesosDirectos() {
        AccesosDirectos.sincronizar(
            autenticado: authService.isAuthenticated,
            usuario: authService.user,
            ubicacionActivaId: authService.ubicacionActualKey
        )
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if authService.isAuthenticated {
                    HomeView()
                        .environmentObject(authService)
                        .transition(.opacity)
                } else {
                    LoginView()
                        .environmentObject(authService)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.35), value: authService.isAuthenticated)
            .environment(\.managedObjectContext, persistenceController.container.viewContext)
            .onAppear {
                PushNotificationManager.shared.configurar(authService)
                authService.loadTokenFromKeychain()
                // Sesión restaurada: registra el token solo si el residencial tiene push habilitado.
                if authService.isAuthenticated && authService.pushHabilitado {
                    Task { await PushNotificationManager.shared.sincronizar(forzar: false) }
                }
            }
            .onChange(of: firmaAccesosDirectos) { _, _ in sincronizarAccesosDirectos() }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active && authService.isAuthenticated {
                    Task {
                        await authService.validarSesionActiva()
                    }
                    iniciarValidacionPeriodica()
                } else {
                    validacionPeriodicaTask?.cancel()
                    validacionPeriodicaTask = nil
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .tokenInvalido)) { notification in
                let mensaje = notification.userInfo?["mensaje"] as? String
                let revocado = notification.userInfo?["revocado"] as? Bool ?? false
                validacionPeriodicaTask?.cancel()
                validacionPeriodicaTask = nil
                Task { @MainActor in
                    // Acceso revocado por el backend: baja el token push antes de limpiar la sesión.
                    if revocado {
                        await authService.cerrarSesion()
                    } else {
                        authService.logout()
                    }
                    if let mensaje = mensaje {
                        authService.errorMessage = mensaje
                    }
                }
            }
        }
    }

    /// Mientras la app esté activa, vuelve a validar la sesión cada minuto
    /// (además de al volver a primer plano), sin esperar a que el usuario
    /// minimice/reabra la app.
    private func iniciarValidacionPeriodica() {
        validacionPeriodicaTask?.cancel()
        validacionPeriodicaTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60 * 1_000_000_000)
                if Task.isCancelled { break }
                await authService.validarSesionActiva()
            }
        }
    }
}
