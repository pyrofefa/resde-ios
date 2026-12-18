//
//  VehiculosViewModel.swift
//  resde
//
//  CRUD dinámico de vehículos (paridad con Android 1.1.0): lista, alta, edición y baja.
//

import SwiftUI
import Combine

// MARK: - Modelos

struct VehiculoItem: Identifiable, Equatable {
    let id: Int
    var ubicacionId: Int?
    var tipo: Int
    var tipoDescripcion: String?
    var marcaAutoId: Int?
    var marca: String?
    var modelo: String?
    var anio: Int?
    var color: String?
    var placa: String
    var residenteUserId: Int?
    var propietario: String?

    init?(json: [String: Any]) {
        guard let id = entero(json["id"]) else { return nil }
        self.id = id
        ubicacionId = entero(json["ubicacion_id"])
        tipo = entero(json["tipo"]) ?? 1
        tipoDescripcion = texto(json["tipo_descripcion"])
        marcaAutoId = entero(json["marca_auto_id"])
        marca = texto(json["marca"])
        modelo = texto(json["modelo"])
        anio = entero(json["anio"])
        color = texto(json["color"])
        placa = texto(json["placa"]) ?? ""
        residenteUserId = entero(json["residente_user_id"])
        propietario = texto(json["propietario"])
    }

    var tipoNombre: String {
        if let d = tipoDescripcion, !d.isEmpty { return d }
        switch tipo {
        case 1: return "Automóvil"
        case 2: return "Camioneta"
        case 3: return "Motocicleta"
        default: return "Otro"
        }
    }

    /// "{marca} {modelo} {anio} • {color}" o "Sin detalles adicionales".
    var detalle: String {
        let modeloLinea = [marca, modelo, anio.map(String.init)]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        let partes = [modeloLinea, color ?? ""].filter { !$0.isEmpty }
        return partes.isEmpty ? "Sin detalles adicionales" : partes.joined(separator: " • ")
    }

    /// "{placa - marca - modelo}" para el diálogo de baja.
    var descripcionBaja: String {
        [placa, marca ?? "", modelo ?? ""].filter { !$0.isEmpty }.joined(separator: " - ")
    }
}

struct VehiculoTipo: Identifiable, Equatable {
    let id: Int
    let descripcion: String
}

struct VehiculoMarca: Identifiable, Equatable {
    let id: Int
    let descripcion: String
}

struct VehiculoResidente: Identifiable, Equatable {
    let id: Int
    let nombre: String
}

private func entero(_ valor: Any?) -> Int? {
    switch valor {
    case let n as Int: return n
    case let n as Double: return Int(n)
    case let s as String: return Int(s)
    default: return nil
    }
}

private func texto(_ valor: Any?) -> String? {
    guard let s = valor as? String else { return nil }
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? nil : t
}

let tiposVehiculoPorDefecto: [VehiculoTipo] = [
    VehiculoTipo(id: 1, descripcion: "Automóvil"),
    VehiculoTipo(id: 2, descripcion: "Camioneta"),
    VehiculoTipo(id: 3, descripcion: "Motocicleta"),
    VehiculoTipo(id: 4, descripcion: "Otro")
]

/// Normaliza la placa: sin espacios, puntos ni guiones, en mayúsculas.
func normalizarPlaca(_ placa: String) -> String {
    placa.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "[\\s.\\-]", with: "", options: .regularExpression)
        .uppercased()
}

// MARK: - Catálogos + residentes (compartido por listado y formulario)

struct CatalogosVehiculos {
    var tipos: [VehiculoTipo] = tiposVehiculoPorDefecto
    var marcas: [VehiculoMarca] = []
    var residentes: [VehiculoResidente] = []
}

private func parsearCatalogos(_ json: [String: Any]) -> CatalogosVehiculos {
    var cat = CatalogosVehiculos()
    if let tipos = json["tipos"] as? [[String: Any]] {
        let lista = tipos.compactMap { d -> VehiculoTipo? in
            guard let id = entero(d["id"]), let desc = texto(d["descripcion"]) else { return nil }
            return VehiculoTipo(id: id, descripcion: desc)
        }
        if !lista.isEmpty { cat.tipos = lista }
    }
    let marcas = (json["marcas"] as? [[String: Any]]) ?? []
    cat.marcas = marcas.compactMap { d in
        guard let id = entero(d["id"]), let desc = texto(d["descripcion"]) else { return nil }
        return VehiculoMarca(id: id, descripcion: desc)
    }
    let residentes = (json["residentes"] as? [[String: Any]]) ?? []
    cat.residentes = residentes.compactMap { d in
        guard let id = entero(d["id"]), let nombre = texto(d["nombre_completo"]) else { return nil }
        return VehiculoResidente(id: id, nombre: nombre)
    }
    return cat
}

// MARK: - Servicio

private enum VehiculosAPI {
    static let base = "https://resde.aseenti.com.mx/api/v1/vehiculos"

    static func get(_ ruta: String, query: [String: String] = [:], token: String) async throws -> (Data, HTTPURLResponse) {
        var comps = URLComponents(string: "\(base)/\(ruta)")!
        if !query.isEmpty { comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: comps.url!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        checkTokenInvalido(response, data: data)
        return (data, response as! HTTPURLResponse)
    }

    static func post(_ ruta: String, body: [String: Any], token: String) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: URL(string: "\(base)/\(ruta)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        checkTokenInvalido(response, data: data)
        return (data, response as! HTTPURLResponse)
    }
}

// MARK: - Listado

@MainActor
class VehiculosViewModel: ObservableObject {
    @Published var vehiculos: [VehiculoItem] = []
    @Published var isLoading = false
    @Published var isDeleting = false
    @Published var errorMessage = ""
    @Published var showError = false
    @Published var showSuccessToast = false
    @Published var successMessage = ""

    private let authService: AuthService

    init() {
        self.authService = AuthService(mockData: false)
        self.authService.loadTokenFromKeychain()
    }

    func mostrarToast(_ mensaje: String) {
        successMessage = mensaje
        showSuccessToast = true
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            showSuccessToast = false
        }
    }

    /// `GET v1/vehiculos/lista?ubicacion_id=`. Con `silencioso` (pull-to-refresh) no muestra el loader.
    func loadVehiculos(ubicacionId: Int, silencioso: Bool = false) async {
        guard let token = authService.token else {
            errorMessage = "No autenticado"
            showError = true
            return
        }
        if !silencioso { isLoading = true }
        showError = false
        defer { isLoading = false }

        do {
            let (data, response) = try await VehiculosAPI.get("lista", query: ["ubicacion_id": String(ubicacionId)], token: token)
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            guard (200...299).contains(response.statusCode), (json["success"] as? Bool) != false else {
                errorMessage = mensajeDeErrores(data) ?? "Error al cargar vehículos"
                showError = true
                return
            }
            let lista = (json["vehiculos"] as? [[String: Any]]) ?? []
            vehiculos = lista.compactMap { VehiculoItem(json: $0) }
        } catch is CancellationError {
            // Cancelado (p. ej. salió de la pantalla).
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            errorMessage = "Error al cargar vehículos"
            showError = true
        }
    }

    /// `POST v1/vehiculos/baja` con `{ "id": … }`.
    func darDeBaja(_ vehiculo: VehiculoItem) async {
        guard let token = authService.token else { return }
        isDeleting = true
        showError = false
        defer { isDeleting = false }

        do {
            let (data, response) = try await VehiculosAPI.post("baja", body: ["id": vehiculo.id], token: token)
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if (200...299).contains(response.statusCode), (json["success"] as? Bool) != false {
                vehiculos.removeAll { $0.id == vehiculo.id }
                mostrarToast(mensajeDelServidor(data) ?? "Vehículo dado de baja correctamente")
            } else {
                errorMessage = mensajeDeErrores(data) ?? "Error al dar de baja el vehículo"
                showError = true
            }
        } catch {
            errorMessage = "Error al dar de baja el vehículo"
            showError = true
        }
    }
}

// MARK: - Formulario (alta / edición)

@MainActor
class VehiculoFormViewModel: ObservableObject {
    // Campos
    @Published var tipoId: Int = 1
    @Published var marcaId: Int?
    @Published var anio: Int?
    @Published var residenteId: Int?
    @Published var placa = ""
    @Published var modelo = ""
    @Published var color = ""

    @Published var ubicacionId: Int
    @Published var catalogos = CatalogosVehiculos()
    @Published var isLoading = false
    @Published var isSaving = false
    @Published var errorPlaca: String?
    @Published var errorMessage: String?

    let editando: VehiculoItem?
    private let authService: AuthService

    /// Años disponibles: `AñoActual+1` a 1950.
    let anios: [Int] = {
        let actual = Calendar.current.component(.year, from: Date())
        return Array((1950...(actual + 1)).reversed())
    }()

    var esEdicion: Bool { editando != nil }

    init(ubicacionId: Int, editando: VehiculoItem?) {
        self.ubicacionId = ubicacionId
        self.editando = editando
        self.authService = AuthService(mockData: false)
        self.authService.loadTokenFromKeychain()

        if let v = editando {
            tipoId = v.tipo
            marcaId = v.marcaAutoId
            anio = v.anio
            residenteId = v.residenteUserId
            placa = v.placa
            modelo = v.modelo ?? ""
            color = v.color ?? ""
            if let u = v.ubicacionId { self.ubicacionId = u }
        }
    }

    /// Catálogos de `vehiculos/lista` con fallback a `vehiculos/catalogos`.
    func cargarCatalogos() async {
        guard let token = authService.token, ubicacionId > 0 else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            let (data, response) = try await VehiculosAPI.get("lista", query: ["ubicacion_id": String(ubicacionId)], token: token)
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if (200...299).contains(response.statusCode), (json["success"] as? Bool) != false {
                catalogos = parsearCatalogos(json)
            } else {
                let (dataCat, respCat) = try await VehiculosAPI.get("catalogos", token: token)
                if (200...299).contains(respCat.statusCode),
                   let jsonCat = try? JSONSerialization.jsonObject(with: dataCat) as? [String: Any] {
                    let residentes = catalogos.residentes
                    catalogos = parsearCatalogos(jsonCat)
                    catalogos.residentes = residentes
                }
            }
        } catch {
            errorMessage = "Error al cargar catálogos de vehículos"
        }
        normalizarSeleccion()
    }

    /// En alta, al cambiar de ubicación se limpia el propietario y se recargan los residentes.
    func cambiarUbicacion(_ id: Int) async {
        guard id != ubicacionId else { return }
        ubicacionId = id
        residenteId = nil
        await cargarCatalogos()
    }

    private func normalizarSeleccion() {
        if let m = marcaId, !catalogos.marcas.contains(where: { $0.id == m }) { marcaId = nil }
        if let r = residenteId, !catalogos.residentes.contains(where: { $0.id == r }) { residenteId = nil }
        if !catalogos.tipos.contains(where: { $0.id == tipoId }), let primero = catalogos.tipos.first {
            tipoId = primero.id
        }
    }

    /// Devuelve true si se guardó correctamente. `mensajeExito` trae el texto para el toast.
    func guardar() async -> String? {
        let placaNormalizada = normalizarPlaca(placa)
        guard !placaNormalizada.isEmpty else {
            errorPlaca = "La placa es obligatoria"
            return nil
        }
        errorPlaca = nil
        guard ubicacionId > 0 else {
            errorMessage = "Selecciona una ubicación válida"
            return nil
        }
        guard let token = authService.token else {
            errorMessage = "No autenticado"
            return nil
        }

        let modeloLimpio = modelo.trimmingCharacters(in: .whitespacesAndNewlines)
        let colorLimpio = color.trimmingCharacters(in: .whitespacesAndNewlines)

        var body: [String: Any] = [
            "tipo": tipoId,
            "placa": placaNormalizada,
            "marca_auto_id": marcaId.map { $0 as Any } ?? NSNull(),
            "modelo": modeloLimpio.isEmpty ? NSNull() : modeloLimpio,
            "anio": anio.map { $0 as Any } ?? NSNull(),
            "color": colorLimpio.isEmpty ? NSNull() : colorLimpio,
            "residente_user_id": residenteId.map { $0 as Any } ?? NSNull()
        ]
        if let v = editando {
            body["id"] = v.id
        } else {
            body["ubicacion_id"] = ubicacionId
        }

        isSaving = true
        errorMessage = nil
        defer { isSaving = false }

        do {
            let (data, response) = try await VehiculosAPI.post(esEdicion ? "editar" : "registrar", body: body, token: token)
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if (200...299).contains(response.statusCode), (json["success"] as? Bool) != false {
                return mensajeDelServidor(data)
                    ?? (esEdicion ? "Vehículo actualizado correctamente" : "Vehículo registrado correctamente")
            }
            errorMessage = mensajeDeErrores(data) ?? "No fue posible guardar el vehículo"
        } catch {
            errorMessage = "Error de conexión al guardar vehículo"
        }
        return nil
    }
}
