//
//  AbrirPlumaIntent.swift
//  resde
//
//  Siri y app Atajos (App Intents): "Dame acceso en RESDE", "Abrir pluma en RESDE" y
//  "Abrir pluma de {calle y número} en RESDE".
//

import AppIntents

struct UbicacionEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Ubicación"
    static let defaultQuery = UbicacionQuery()

    let id: String
    let nombre: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(nombre)")
    }
}

struct UbicacionQuery: EntityStringQuery {
    private func todas() -> [UbicacionEntity] {
        guard let usuario = AbrirPlumaService.sesionGuardada()?.usuario else { return [] }
        let activa = AbrirPlumaService.ubicacionActiva(usuario)?.id
        // La ubicación activa va primero.
        return usuario.ubicaciones
            .sorted { ($0.key == activa ? "0" : "1") + $0.key < ($1.key == activa ? "0" : "1") + $1.key }
            .map { UbicacionEntity(id: $0.key, nombre: $0.value) }
    }

    func entities(for identifiers: [String]) async throws -> [UbicacionEntity] {
        todas().filter { identifiers.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [UbicacionEntity] {
        let buscado = AbrirPlumaService.normalizar(string)
        return todas().filter { AbrirPlumaService.normalizar($0.nombre).contains(buscado) }
    }

    func suggestedEntities() async throws -> [UbicacionEntity] {
        todas()
    }
}

struct AbrirPlumaIntent: AppIntent {
    static let title: LocalizedStringResource = "Abrir pluma"
    static let description = IntentDescription("Abre la pluma de acceso de tu residencial.")
    /// No se ejecuta con el teléfono bloqueado.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static let openAppWhenRun = false

    @Parameter(title: "Ubicación")
    var ubicacion: UbicacionEntity?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let resultado = await AbrirPlumaService.abrir(ubicacionId: ubicacion?.id)
        return .result(dialog: "\(resultado.mensaje)")
    }
}

struct ResdeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AbrirPlumaIntent(),
            phrases: [
                "Dame acceso en \(.applicationName)",
                "Abrir pluma en \(.applicationName)",
                "Abrir pluma de \(\.$ubicacion) en \(.applicationName)"
            ],
            shortTitle: "Abrir pluma",
            systemImageName: "lock.open.fill"
        )
    }
}
