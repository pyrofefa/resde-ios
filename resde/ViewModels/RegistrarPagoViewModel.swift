//
//  RegistrarPagoViewModel.swift
//  resde
//
//  Registro de pagos: cuota mensual, cuota anual y pago de evento (paridad con
//  `RegistrarPagoActivity` de Android 1.1.0).
//

import Foundation
import Combine

// MARK: - Utilidades

/// Formato de moneda: `$12,450.00`.
func formatoMoneda(_ valor: Double) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.minimumFractionDigits = 2
    formatter.maximumFractionDigits = 2
    formatter.usesGroupingSeparator = true
    formatter.locale = Locale(identifier: "en_US")
    return "$" + (formatter.string(from: NSNumber(value: valor)) ?? String(format: "%.2f", valor))
}

/// Mensaje de error de un cuerpo de respuesta: `errors` → `message` → `msj`.
func mensajeDeErrores(_ data: Data?) -> String? {
    guard let data,
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    if let texto = json["errors"] as? String, !texto.isEmpty { return texto }
    if let lista = json["errors"] as? [String], !lista.isEmpty { return lista.joined(separator: "\n") }
    if let dict = json["errors"] as? [String: Any] {
        let mensajes = dict.keys.sorted().flatMap { clave -> [String] in
            switch dict[clave] {
            case let s as String: return [s]
            case let a as [String]: return a
            default: return []
            }
        }
        if !mensajes.isEmpty { return mensajes.joined(separator: "\n") }
    }
    return mensajeDelServidor(data)
}

// MARK: - Modelos de respuesta

private struct RespuestaPago<T: Decodable>: Decodable {
    let success: Bool?
    let data: T?
    let message: String?
}

struct MetodoPagoItem: Decodable, Identifiable, Hashable {
    let id: Int
    let descripcion: String
}

struct MesMantenimientoItem: Decodable, Identifiable {
    let mes: String
    let numero: Int
    let anio: Int
    let cuota: FlexibleNumber?
    let abono: FlexibleNumber?
    let resta: FlexibleNumber?
    let abonado: Bool?
    let pagado_completo: Bool?
    let seleccionable: Bool?

    var id: String { "\(anio)-\(numero)" }
    var restaValor: Double { resta?.value ?? 0 }
    var cuotaValor: Double { cuota?.value ?? 0 }
    var abonoValor: Double { abono?.value ?? 0 }
    var esSeleccionable: Bool { seleccionable ?? false }
    var estaPagado: Bool { pagado_completo ?? false }
}

struct AnioDetalleMantenimiento: Decodable {
    let anio: Int?
    let meses: [MesMantenimientoItem]?
}

struct DatosMantenimientoData: Decodable {
    let metodos: [MetodoPagoItem]?
    let anios_disponibles: [Int]?
    let anios_detalle: [String: AnioDetalleMantenimiento]?
}

struct AnioCandidatoAnual: Decodable, Identifiable {
    let anio: Int
    let disponible: Bool?
    let estatus: String?
    let motivo: String?

    var id: Int { anio }
    var estaDisponible: Bool { disponible ?? false }

    var etiqueta: String {
        "\(anio) (\(estaDisponible ? "Disponible" : (estatus ?? "No disponible")))"
    }
}

struct DatosAnualData: Decodable {
    let hay_anio_disponible: Bool?
    let motivo: String?
    let metodos: [MetodoPagoItem]?
    let anios: [AnioCandidatoAnual]?
    let anio: Int?
    let con_descuento_default: Bool?
    let importe_anual: FlexibleNumber?
    let importe_anual_sin_desc: FlexibleNumber?
    let monto_a_pagar: FlexibleNumber?
    let meses_cobrados_con_desc: Int?
    let meses_cobrados_sin_desc: Int?
    let referencia_sugerida: String?
}

struct AreaComunResumen: Decodable {
    let nombre: String?
}

struct EventoPendientePago: Decodable, Identifiable {
    let id: Int
    let titulo: String?
    let fecha_inicio: String?
    let dia_completo: Bool?
    let hora_inicio: String?
    let hora_fin: String?
    let area_comun: AreaComunResumen?
    let reservado_por: String?
    let monto_requerido: FlexibleNumber?
    let resta: FlexibleNumber?
    let referencia_sugerida: String?

    var restaValor: Double { resta?.value ?? 0 }
    var tituloTexto: String { (titulo?.isEmpty == false ? titulo : nil) ?? "Reserva de área común" }
    var areaNombre: String? { area_comun?.nombre.flatMap { $0.isEmpty ? nil : $0 } }

    var horario: String {
        if dia_completo == true { return "Todo el día" }
        if let h1 = hora_inicio, let h2 = hora_fin, !h1.isEmpty, !h2.isEmpty { return "\(h1) - \(h2)" }
        return "Horario por definir"
    }

    /// Texto del selector: "{titulo} • {área} ({fecha})".
    var etiqueta: String {
        let area = areaNombre.map { " • \($0)" } ?? ""
        let fecha = (fecha_inicio?.isEmpty == false) ? " (\(fecha_inicio!))" : ""
        return "\(tituloTexto)\(area)\(fecha)"
    }
}

struct DatosEventosPendientes: Decodable {
    let metodos: [MetodoPagoItem]?
    let eventos_pendientes: [EventoPendientePago]?
}

private struct CatalogosPagoData: Decodable {
    let metodos: [MetodoPagoItem]?
}

private struct SugerirReferenciaData: Decodable {
    let referencia: String?
}

private struct VerificarReferenciaBancoData: Decodable {
    let existe: Bool?
    let total_coincidencias: Int?
}

// MARK: - Estado de la pantalla

enum TipoPagoRegistro: Int, CaseIterable, Identifiable {
    case mensual, anual, evento
    var id: Int { rawValue }

    var titulo: String {
        switch self {
        case .mensual: return "Cuota Mensual"
        case .anual: return "Cuota Anual"
        case .evento: return "Evento"
        }
    }
}

struct MesSeleccionado {
    let mes: MesMantenimientoItem
    var abono: Double
}

/// Alerta de la pantalla (confirmación o resultado del registro).
struct AlertaRegistroPago: Identifiable {
    enum Clase { case confirmar, exito, error }
    let id = UUID()
    let clase: Clase
    let titulo: String
    let mensaje: String
}

@MainActor
final class RegistrarPagoViewModel: ObservableObject {
    // Ubicación
    @Published var ubicacionId: Int
    @Published var tipo: TipoPagoRegistro = .mensual

    // Mensual
    @Published var datosMantenimiento: DatosMantenimientoData?
    @Published var anioVisible: Int?
    @Published var seleccion: [String: MesSeleccionado] = [:]
    @Published var mensajeVacioMensual: String?

    // Anual
    @Published var datosAnual: DatosAnualData?
    @Published var anioAnual: Int?
    @Published var mensajeAnual: String?

    // Evento
    @Published var eventos: [EventoPendientePago]?
    @Published var eventoSeleccionadoId: Int?
    @Published var mensajeVacioEventos: String?

    // Campos compartidos
    @Published var metodos: [MetodoPagoItem] = []
    @Published var metodoId: Int?
    @Published var fecha = Date()
    @Published var referencia = ""
    @Published var referenciaEditadaManualmente = false
    @Published var referenciaBanco = ""
    @Published var alertaReferenciaBanco: String?
    @Published var descripcion = ""

    // UI
    @Published var isLoading = false
    @Published var toast: String?
    @Published var alerta: AlertaRegistroPago?
    private(set) var registroExitoso = false

    private weak var authService: AuthService?
    private var sugerirTask: Task<Void, Never>?
    private var verificarBancoTask: Task<Void, Never>?
    private let baseURL = "https://resde.aseenti.com.mx/api/v1"

    init(ubicacionId: Int) {
        self.ubicacionId = ubicacionId
    }

    func configurar(_ authService: AuthService) {
        self.authService = authService
    }

    // MARK: Derivados

    var fechaTexto: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: fecha)
    }

    var seleccionOrdenada: [MesSeleccionado] {
        seleccion.values.sorted { ($0.mes.anio, $0.mes.numero) < ($1.mes.anio, $1.mes.numero) }
    }

    var aniosMensual: [Int] { datosMantenimiento?.anios_disponibles ?? [] }

    var mesesDelAnioVisible: [MesMantenimientoItem] {
        guard let anio = anioVisible else { return [] }
        return datosMantenimiento?.anios_detalle?[String(anio)]?.meses ?? []
    }

    var candidatoAnual: AnioCandidatoAnual? {
        datosAnual?.anios?.first { $0.anio == anioAnual }
    }

    var anualDisponible: Bool {
        guard let datos = datosAnual, anioAnual != nil else { return false }
        return (datos.hay_anio_disponible ?? false) && (candidatoAnual == nil || candidatoAnual!.estaDisponible)
    }

    var eventoSeleccionado: EventoPendientePago? {
        eventos?.first { $0.id == eventoSeleccionadoId }
    }

    var total: Double {
        switch tipo {
        case .mensual: return seleccion.values.reduce(0) { $0 + $1.abono }
        case .anual: return anualDisponible ? (datosAnual?.monto_a_pagar?.value ?? 0) : 0
        case .evento: return eventoSeleccionado?.restaValor ?? 0
        }
    }

    // MARK: Red

    private func solicitud(_ ruta: String, metodo: String = "GET", query: [String: String] = [:]) -> URLRequest? {
        var comps = URLComponents(string: "\(baseURL)/\(ruta)")
        if !query.isEmpty {
            comps?.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = comps?.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = metodo
        request.setValue("Bearer \(authService?.token ?? "")", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func obtener<T: Decodable>(_ tipo: T.Type, ruta: String, query: [String: String] = [:])
        async -> (datos: T?, mensaje: String?) {
        guard let request = solicitud(ruta, query: query) else { return (nil, "URL inválida") }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            checkTokenInvalido(response, data: data)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(status) else { return (nil, mensajeDeErrores(data)) }
            let decoded = try JSONDecoder().decode(RespuestaPago<T>.self, from: data)
            if decoded.success == false { return (nil, decoded.message) }
            return (decoded.data, decoded.message)
        } catch {
            print("❌ \(ruta): \(error)")
            return (nil, nil)
        }
    }

    // MARK: Carga por pestaña

    func cargarPestanaActual() async {
        guard ubicacionId > 0 else { mostrarToast("No hay una ubicación seleccionada"); return }
        switch tipo {
        case .mensual:
            if datosMantenimiento != nil { sugerirReferenciaMensual() } else { await cargarMantenimiento() }
        case .anual:
            if let datos = datosAnual { pintarAnual(datos) } else { await cargarAnual(anio: nil) }
        case .evento:
            if let lista = eventos { pintarEventos(lista) } else { await cargarEventos() }
        }
    }

    private func cargarMantenimiento() async {
        isLoading = true
        defer { isLoading = false }
        let r = await obtener(DatosMantenimientoData.self, ruta: "pagos/mantenimiento/datos",
                              query: ["ubicacion_id": String(ubicacionId)])
        if let datos = r.datos {
            datosMantenimiento = datos
            actualizarMetodos(datos.metodos ?? [])
            pintarMantenimiento(datos)
        } else {
            mensajeVacioMensual = r.mensaje ?? "No fue posible cargar mensualidades pendientes."
            await cargarCatalogosSiFaltanMetodos()
        }
    }

    private func pintarMantenimiento(_ datos: DatosMantenimientoData) {
        let anios = datos.anios_disponibles ?? []
        guard !anios.isEmpty else {
            mensajeVacioMensual = "No hay mensualidades pendientes para esta ubicación."
            return
        }
        mensajeVacioMensual = nil
        if anioVisible == nil || !anios.contains(anioVisible!) { anioVisible = anios.first }
    }

    private func cargarAnual(anio: Int?) async {
        isLoading = true
        defer { isLoading = false }
        var query = ["ubicacion_id": String(ubicacionId)]
        if let anio { query["anio"] = String(anio) }
        let r = await obtener(DatosAnualData.self, ruta: "pagos/anual/datos", query: query)
        if let datos = r.datos {
            datosAnual = datos
            actualizarMetodos(datos.metodos ?? [])
            pintarAnual(datos)
        } else {
            datosAnual = nil
            anioAnual = nil
            mensajeAnual = r.mensaje ?? "No fue posible consultar la anualidad."
            await cargarCatalogosSiFaltanMetodos()
        }
    }

    private func pintarAnual(_ datos: DatosAnualData) {
        let candidatos = datos.anios ?? []
        if !candidatos.isEmpty {
            let elegido = candidatos.first { $0.anio == datos.anio }
                ?? candidatos.first { $0.estaDisponible }
                ?? candidatos.first
            anioAnual = elegido?.anio
        } else {
            anioAnual = datos.anio
        }

        if anualDisponible {
            mensajeAnual = nil
            if !referenciaEditadaManualmente, let sugerida = datos.referencia_sugerida, !sugerida.isEmpty {
                referencia = sugerida
            }
        } else {
            mensajeAnual = candidatoAnual?.motivo ?? datos.motivo
                ?? "No hay anualidad disponible para esta ubicación."
            if !referenciaEditadaManualmente { referencia = "" }
        }
    }

    /// El usuario eligió otro año candidato: se vuelve a consultar con ese año.
    func elegirAnioAnual(_ anio: Int) async {
        guard anio != datosAnual?.anio else { return }
        referenciaEditadaManualmente = false
        await cargarAnual(anio: anio)
    }

    private func cargarEventos() async {
        isLoading = true
        defer { isLoading = false }
        let r = await obtener(DatosEventosPendientes.self, ruta: "pagos/eventos/pendientes",
                              query: ["ubicacion_id": String(ubicacionId)])
        if let datos = r.datos {
            let lista = datos.eventos_pendientes ?? []
            eventos = lista
            actualizarMetodos(datos.metodos ?? [])
            pintarEventos(lista)
        } else {
            eventos = []
            eventoSeleccionadoId = nil
            mensajeVacioEventos = r.mensaje ?? "No fue posible consultar eventos pendientes."
            await cargarCatalogosSiFaltanMetodos()
        }
    }

    private func pintarEventos(_ lista: [EventoPendientePago]) {
        guard !lista.isEmpty else {
            eventoSeleccionadoId = nil
            mensajeVacioEventos = "No hay eventos pendientes de pago para esta ubicación."
            if !referenciaEditadaManualmente { referencia = "" }
            return
        }
        mensajeVacioEventos = nil
        let actual = lista.first { $0.id == eventoSeleccionadoId } ?? lista[0]
        elegirEvento(actual)
    }

    func elegirEvento(_ evento: EventoPendientePago) {
        eventoSeleccionadoId = evento.id
        guard !referenciaEditadaManualmente else { return }
        if let sugerida = evento.referencia_sugerida, !sugerida.isEmpty {
            referencia = sugerida
        } else {
            solicitarReferencia(tipo: "evento", extra: [
                "evento_id": String(evento.id),
                "fecha": evento.fecha_inicio ?? ""
            ].filter { !$0.value.isEmpty })
        }
    }

    // MARK: Métodos de pago

    private func actualizarMetodos(_ nuevos: [MetodoPagoItem]) {
        guard !nuevos.isEmpty else { return }
        metodos = nuevos
        if metodoId == nil || !nuevos.contains(where: { $0.id == metodoId }) {
            metodoId = nuevos.first?.id
        }
    }

    private func cargarCatalogosSiFaltanMetodos() async {
        guard metodos.isEmpty else { return }
        let r = await obtener(CatalogosPagoData.self, ruta: "pagos/catalogos")
        actualizarMetodos(r.datos?.metodos ?? [])
    }

    // MARK: Selección de mensualidades

    func alternarMes(_ mes: MesMantenimientoItem) {
        guard mes.esSeleccionable else { return }
        if seleccion[mes.id] != nil {
            seleccion[mes.id] = nil
        } else {
            seleccion[mes.id] = MesSeleccionado(mes: mes, abono: mes.restaValor)
        }
        sugerirReferenciaMensual()
    }

    func limpiarSeleccion() {
        seleccion.removeAll()
        referenciaEditadaManualmente = false
        referencia = ""
    }

    /// Valida y aplica el abono de un mes: `0 < monto <= resta` (2 decimales).
    func aplicarAbono(_ texto: String, a mes: MesMantenimientoItem) {
        let limpio = texto.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let valor = Double(limpio), valor > 0 else {
            mostrarToast("Ingresa un monto mayor a 0")
            return
        }
        let redondeado = (valor * 100).rounded() / 100
        guard redondeado <= mes.restaValor + 0.001 else {
            mostrarToast("El abono no puede superar el saldo pendiente (\(formatoMoneda(mes.restaValor)))")
            return
        }
        seleccion[mes.id] = MesSeleccionado(mes: mes, abono: min(redondeado, mes.restaValor))
    }

    // MARK: Referencias

    private func sugerirReferenciaMensual() {
        guard !referenciaEditadaManualmente else { return }
        let ordenados = seleccionOrdenada
        guard let inicio = ordenados.first?.mes, let fin = ordenados.last?.mes else {
            referencia = ""
            return
        }
        solicitarReferencia(tipo: "mantenimiento", extra: [
            "mes_inicio": String(inicio.numero), "anio_inicio": String(inicio.anio),
            "mes_fin": String(fin.numero), "anio_fin": String(fin.anio)
        ])
    }

    /// Botón de regenerar: vuelve a pedir la referencia sugerida de la pestaña activa.
    func regenerarReferencia() {
        referenciaEditadaManualmente = false
        switch tipo {
        case .mensual:
            if seleccion.isEmpty { mostrarToast("Selecciona al menos una mensualidad primero") }
            else { sugerirReferenciaMensual() }
        case .anual:
            if let anio = anioAnual { solicitarReferencia(tipo: "anual", extra: ["anio": String(anio)]) }
            else { mostrarToast("No hay un año seleccionado") }
        case .evento:
            if let ev = eventoSeleccionado {
                solicitarReferencia(tipo: "evento", extra: [
                    "evento_id": String(ev.id), "fecha": ev.fecha_inicio ?? ""
                ].filter { !$0.value.isEmpty })
            } else {
                mostrarToast("Selecciona un evento primero")
            }
        }
    }

    private func solicitarReferencia(tipo: String, extra: [String: String]) {
        sugerirTask?.cancel()
        sugerirTask = Task { [weak self] in
            guard let self else { return }
            var query = extra
            query["tipo"] = tipo
            query["ubicacion_id"] = String(self.ubicacionId)
            let r = await self.obtener(SugerirReferenciaData.self, ruta: "pagos/sugerir-referencia", query: query)
            guard !Task.isCancelled, !self.referenciaEditadaManualmente,
                  let sugerida = r.datos?.referencia, !sugerida.isEmpty else { return }
            self.referencia = sugerida
        }
    }

    /// Con ≥ 4 caracteres y 500 ms de pausa consulta si la referencia bancaria ya existe (aviso no bloqueante).
    func referenciaBancoCambio() {
        verificarBancoTask?.cancel()
        let texto = referenciaBanco.trimmingCharacters(in: .whitespaces)
        guard texto.count >= 4 else {
            alertaReferenciaBanco = nil
            return
        }
        verificarBancoTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self, !Task.isCancelled else { return }
            let r = await self.obtener(VerificarReferenciaBancoData.self,
                                       ruta: "pagos/verificar-referencia-banco",
                                       query: ["referencia_banco": texto])
            guard !Task.isCancelled else { return }
            if r.datos?.existe == true {
                let total = r.datos?.total_coincidencias ?? 0
                self.alertaReferenciaBanco = "Aviso: esta referencia bancaria ya aparece en \(total) pago(s) registrado(s). Puedes continuar si corresponde a un pago conjunto."
            } else {
                self.alertaReferenciaBanco = nil
            }
        }
    }

    // MARK: Cambio de ubicación

    func cambiarUbicacion(_ nueva: Int) async {
        guard nueva != ubicacionId else { return }
        ubicacionId = nueva
        datosMantenimiento = nil
        anioVisible = nil
        seleccion.removeAll()
        mensajeVacioMensual = nil
        datosAnual = nil
        anioAnual = nil
        mensajeAnual = nil
        eventos = nil
        eventoSeleccionadoId = nil
        mensajeVacioEventos = nil
        referenciaEditadaManualmente = false
        referencia = ""
        await cargarPestanaActual()
    }

    // MARK: Validación y envío

    func mostrarToast(_ texto: String) {
        toast = texto
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if self?.toast == texto { self?.toast = nil }
        }
    }

    private var referenciaLimpia: String? { referencia.trimmed.nilSiVacio }
    private var referenciaBancoLimpia: String? { referenciaBanco.trimmed.nilSiVacio }
    private var descripcionLimpia: String? { descripcion.trimmed.nilSiVacio }

    /// Valida y, si todo está bien, abre el diálogo de confirmación con el resumen.
    func validarYConfirmar(ubicacionNombre: String) {
        guard ubicacionId > 0 else { mostrarToast("Selecciona una ubicación válida"); return }
        guard let metodoId else { mostrarToast("Selecciona un método de pago"); return }
        let metodoNombre = metodos.first { $0.id == metodoId }?.descripcion ?? ""

        var lineas = ["Ubicación: \(ubicacionNombre)"]
        let cierre: [String]
        var totalTexto = formatoMoneda(total)

        switch tipo {
        case .mensual:
            guard !seleccion.isEmpty else {
                mostrarToast("Selecciona al menos una mensualidad para registrar el pago")
                return
            }
            lineas.append("Tipo: Cuota Mensual")
            cierre = ["", "Mensualidades:"] + seleccionOrdenada.map {
                "• \($0.mes.mes) \($0.mes.anio): \(formatoMoneda($0.abono))"
            }
        case .anual:
            guard anualDisponible, let anio = anioAnual else {
                mostrarToast("No hay una anualidad disponible para registrar")
                return
            }
            lineas.append("Tipo: Cuota Anual \(anio)")
            cierre = []
        case .evento:
            guard let evento = eventoSeleccionado else {
                mostrarToast("Selecciona un evento pendiente de pago")
                return
            }
            lineas.append("Tipo: Pago de Evento")
            lineas.append("Evento: \(evento.tituloTexto)")
            if let area = evento.areaNombre { lineas.append("Área: \(area)") }
            cierre = []
            totalTexto = formatoMoneda(evento.restaValor)
        }

        lineas.append("Método: \(metodoNombre)")
        lineas.append("Fecha: \(fechaTexto)")
        if let r = referenciaLimpia { lineas.append("Referencia: \(r)") }
        if let rb = referenciaBancoLimpia { lineas.append("Ref. bancaria: \(rb)") }

        let mensaje = (lineas + cierre + ["", "Total: \(totalTexto)"]).joined(separator: "\n")
        alerta = AlertaRegistroPago(clase: .confirmar, titulo: "Confirmar registro de pago", mensaje: mensaje)
    }

    /// Envía el registro del tipo de pago activo.
    func registrar() async {
        guard let metodoId else { return }
        var cuerpo: [String: Any] = [
            "ubicacion_id": ubicacionId,
            "metodo_id": metodoId,
            "fecha": fechaTexto
        ]
        if let r = referenciaLimpia { cuerpo["referencia"] = r }
        if let rb = referenciaBancoLimpia { cuerpo["referencia_banco"] = rb }
        if let d = descripcionLimpia { cuerpo["descripcion"] = d }

        let ruta: String
        switch tipo {
        case .mensual:
            ruta = "pagos/mantenimiento"
            cuerpo["pagos"] = seleccionOrdenada.map {
                ["mes": $0.mes.mes, "anio": $0.mes.anio, "abono": ($0.abono * 100).rounded() / 100] as [String: Any]
            }
        case .anual:
            ruta = "pagos/anual"
            guard let anio = anioAnual else { return }
            cuerpo["anio"] = anio
        case .evento:
            ruta = "pagos/evento"
            guard let evento = eventoSeleccionado else { return }
            cuerpo["evento_id"] = evento.id
            cuerpo["monto"] = evento.restaValor
        }

        guard var request = solicitud(ruta, metodo: "POST") else { return }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        isLoading = true
        defer { isLoading = false }
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: cuerpo)
            let (data, response) = try await URLSession.shared.data(for: request)
            checkTokenInvalido(response, data: data)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let decoded = try? JSONDecoder().decode(RespuestaPago<Pago>.self, from: data)

            if (200...299).contains(status), decoded?.success == true {
                registroExitoso = true
                var detalle = decoded?.message.flatMap { $0.isEmpty ? nil : $0 } ?? "Pago registrado correctamente."
                detalle += "\n"
                if let pago = decoded?.data {
                    if let folio = pago.folio_pago, !folio.isEmpty { detalle += "\nFolio: \(folio)" }
                    if let ref = pago.referencia_pago, !ref.isEmpty { detalle += "\nReferencia: \(ref)" }
                    if pago.monto != nil { detalle += "\nMonto: \(formatoMoneda(pago.montoValor))" }
                    if let estatus = pago.validado_text, !estatus.isEmpty { detalle += "\nEstatus: \(estatus)" }
                }
                alerta = AlertaRegistroPago(clase: .exito, titulo: "Pago registrado", mensaje: detalle)
            } else {
                let mensaje = mensajeDeErrores(data) ?? "Ocurrió un error al registrar el pago."
                alerta = AlertaRegistroPago(clase: .error, titulo: "No se pudo registrar el pago", mensaje: mensaje)
            }
        } catch {
            print("❌ Error al registrar pago: \(error)")
            alerta = AlertaRegistroPago(
                clase: .error, titulo: "No se pudo registrar el pago",
                mensaje: "Ocurrió un error al registrar el pago."
            )
        }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilSiVacio: String? { isEmpty ? nil : self }
}
