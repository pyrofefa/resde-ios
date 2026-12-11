//
//  RegistrarPagoView.swift
//  resde
//
//  Registro de pagos (cuota mensual, anual y evento). Paridad con `RegistrarPagoActivity`.
//

import SwiftUI

struct RegistrarPagoView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var authService: AuthService
    @StateObject private var vm: RegistrarPagoViewModel
    /// Se llama al aceptar el diálogo de pago registrado (para recargar el listado).
    let onRegistrado: () -> Void

    @State private var mesEnAbono: MesMantenimientoItem?
    @State private var abonoTexto = ""

    init(ubicacionId: Int, onRegistrado: @escaping () -> Void) {
        _vm = StateObject(wrappedValue: RegistrarPagoViewModel(ubicacionId: ubicacionId))
        self.onRegistrado = onRegistrado
    }

    private var ubicaciones: [(id: String, nombre: String)] {
        (authService.user?.ubicaciones ?? [:]).sorted { $0.key < $1.key }.map { (id: $0.key, nombre: $0.value) }
    }

    private var ubicacionNombre: String {
        authService.user?.ubicaciones[String(vm.ubicacionId)] ?? ""
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                header

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ubicacionCard

                        Picker("Tipo de pago", selection: $vm.tipo) {
                            ForEach(TipoPagoRegistro.allCases) { Text($0.titulo).tag($0) }
                        }
                        .pickerStyle(.segmented)

                        switch vm.tipo {
                        case .mensual: seccionMensual
                        case .anual: seccionAnual
                        case .evento: seccionEvento
                        }

                        camposCompartidos
                    }
                    .padding(16)
                }
                .scrollDismissesKeyboard(.interactively)
                .opacity(vm.isLoading ? 0.35 : 1)
                .disabled(vm.isLoading)

                footer
            }
            .background(Color.appBackground)

            if vm.isLoading {
                ProgressView()
                    .scaleEffect(1.4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let toast = vm.toast {
                Text(toast)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color.black.opacity(0.85))
                    .cornerRadius(8)
                    .padding(.bottom, 96)
                    .padding(.horizontal, 24)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: vm.toast)
        .task {
            vm.configurar(authService)
            await vm.cargarPestanaActual()
        }
        .onChange(of: vm.tipo) { _, _ in
            vm.referenciaEditadaManualmente = false
            Task { await vm.cargarPestanaActual() }
        }
        .onChange(of: vm.referenciaBanco) { _, _ in vm.referenciaBancoCambio() }
        .alert(
            vm.alerta?.titulo ?? "",
            isPresented: Binding(get: { vm.alerta != nil }, set: { if !$0 { vm.alerta = nil } }),
            presenting: vm.alerta
        ) { alerta in
            switch alerta.clase {
            case .confirmar:
                Button("Registrar") { Task { await vm.registrar() } }
                Button("Cancelar", role: .cancel) {}
            case .exito:
                Button("Aceptar") {
                    onRegistrado()
                    dismiss()
                }
            case .error:
                Button("Entendido", role: .cancel) {}
            }
        } message: { alerta in
            Text(alerta.mensaje)
        }
        .alert(
            mesEnAbono.map { "Abono para \($0.mes) \($0.anio)" } ?? "Abono",
            isPresented: Binding(get: { mesEnAbono != nil }, set: { if !$0 { mesEnAbono = nil } }),
            presenting: mesEnAbono
        ) { mes in
            TextField("0.00", text: $abonoTexto)
                .keyboardType(.decimalPad)
            Button("Aplicar") { vm.aplicarAbono(abonoTexto, a: mes) }
            Button("Cancelar", role: .cancel) {}
        } message: { mes in
            Text("Saldo pendiente (resta): \(formatoMoneda(mes.restaValor))\nIngresa el monto a abonar (puede ser pago parcial).")
        }
    }

    // MARK: - Encabezado, ubicación y pie

    private var header: some View {
        HStack {
            Button(action: { dismiss() }) {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
            }
            Text("Registrar Pago")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)
            Spacer()
        }
        .padding(16)
        .background(Color(red: 0.05, green: 0.2, blue: 0.35))
    }

    @ViewBuilder
    private var ubicacionCard: some View {
        let contenido = HStack(spacing: 12) {
            Image(systemName: "house.fill")
                .font(.system(size: 20))
                .foregroundColor(.blue)
            VStack(alignment: .leading, spacing: 4) {
                Text("Ubicación")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                    .textCase(.uppercase)
                Text(ubicacionNombre)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.primary)
            }
            Spacer()
            if ubicaciones.count > 1 {
                Image(systemName: "chevron.down").foregroundColor(.secondary)
            }
        }
        .padding(16)
        .background(Color.cardBackground)
        .cornerRadius(12)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.gray.opacity(0.2), lineWidth: 1))

        if ubicaciones.count > 1 {
            Menu {
                ForEach(ubicaciones, id: \.id) { ubicacion in
                    Button(ubicacion.nombre) {
                        if let id = Int(ubicacion.id) { Task { await vm.cambiarUbicacion(id) } }
                    }
                }
            } label: { contenido }
        } else {
            contenido
        }
    }

    private var footer: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Total a pagar")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Text(formatoMoneda(vm.total))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.blue)
            }
            Button(action: { vm.validarYConfirmar(ubicacionNombre: ubicacionNombre) }) {
                Text("Registrar pago")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(Color.blue)
                    .cornerRadius(12)
            }
            .disabled(vm.isLoading)
            .opacity(vm.isLoading ? 0.6 : 1)
        }
        .padding(16)
        .background(Color.cardBackground)
    }

    // MARK: - Cuota mensual

    @ViewBuilder
    private var seccionMensual: some View {
        if let mensaje = vm.mensajeVacioMensual {
            tarjetaMensaje(mensaje)
        } else if !vm.aniosMensual.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(vm.aniosMensual, id: \.self) { anio in
                        Button(String(anio)) { vm.anioVisible = anio }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(vm.anioVisible == anio ? .white : .blue)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(vm.anioVisible == anio ? Color.blue : Color.blue.opacity(0.1))
                            .clipShape(Capsule())
                    }
                }
            }

            if !vm.seleccion.isEmpty {
                HStack {
                    Text(vm.seleccion.count == 1
                         ? "1 mensualidad seleccionada"
                         : "\(vm.seleccion.count) mensualidades seleccionadas")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("Limpiar selección") { vm.limpiarSeleccion() }
                        .font(.system(size: 13, weight: .semibold))
                }
            }

            VStack(spacing: 8) {
                ForEach(vm.mesesDelAnioVisible) { mes in
                    filaMes(mes)
                }
            }
        }
    }

    private func filaMes(_ mes: MesMantenimientoItem) -> some View {
        let seleccionado = vm.seleccion[mes.id]
        return HStack(spacing: 12) {
            Image(systemName: seleccionado != nil ? "checkmark.square.fill" : "square")
                .font(.system(size: 22))
                .foregroundColor(mes.esSeleccionable ? .blue : .gray.opacity(0.4))

            VStack(alignment: .leading, spacing: 4) {
                Text("\(mes.mes) \(mes.anio)")
                    .font(.system(size: 15, weight: .semibold))
                Text("Cuota \(formatoMoneda(mes.cuotaValor)) • Abonado \(formatoMoneda(mes.abonoValor)) • Resta \(formatoMoneda(mes.restaValor))")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer()

            if mes.estaPagado {
                Text("Pagado")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.green)
            } else if let seleccionado {
                // Tocar el abono permite pagar menos que el saldo (pago parcial).
                Button(action: {
                    abonoTexto = String(format: "%.2f", seleccionado.abono)
                    mesEnAbono = mes
                }) {
                    Text(formatoMoneda(seleccionado.abono))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.blue)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.blue.opacity(0.1))
                        .cornerRadius(8)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(Color.cardBackground)
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(seleccionado != nil ? Color.blue : Color.gray.opacity(0.2), lineWidth: seleccionado != nil ? 1.5 : 1)
        )
        .opacity(mes.esSeleccionable ? 1 : 0.55)
        .contentShape(Rectangle())
        .onTapGesture { vm.alternarMes(mes) }
    }

    // MARK: - Cuota anual

    @ViewBuilder
    private var seccionAnual: some View {
        if let candidatos = vm.datosAnual?.anios, !candidatos.isEmpty {
            Menu {
                ForEach(candidatos) { candidato in
                    Button(candidato.etiqueta) { Task { await vm.elegirAnioAnual(candidato.anio) } }
                }
            } label: {
                selectorEtiqueta(titulo: "Año", valor: vm.candidatoAnual?.etiqueta ?? "Selecciona")
            }
        }

        if vm.datosAnual == nil, let mensaje = vm.mensajeAnual {
            resumenAnual(titulo: "Anualidad no disponible", detalle: mensaje, disponible: false)
        } else if let datos = vm.datosAnual {
            if vm.anualDisponible, let anio = vm.anioAnual {
                let detalle: String = (datos.con_descuento_default ?? false)
                    ? "Aplica tarifa con descuento (\(datos.meses_cobrados_con_desc ?? 12) meses): \(formatoMoneda(datos.importe_anual?.value ?? 0))\nTarifa regular (\(datos.meses_cobrados_sin_desc ?? 12) meses): \(formatoMoneda(datos.importe_anual_sin_desc?.value ?? 0))"
                    : "Tarifa anual (\(datos.meses_cobrados_sin_desc ?? 12) meses): \(formatoMoneda(datos.monto_a_pagar?.value ?? 0))"
                resumenAnual(titulo: "Pago anual \(anio)", detalle: detalle, disponible: true)
            } else {
                resumenAnual(
                    titulo: "Anualidad no disponible",
                    detalle: vm.mensajeAnual ?? "No hay anualidad disponible para esta ubicación.",
                    disponible: false
                )
            }
        }
    }

    private func resumenAnual(titulo: String, detalle: String, disponible: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(titulo).font(.system(size: 16, weight: .bold))
            Text(detalle)
                .font(.system(size: 13))
                .foregroundColor(disponible ? .green : .red)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.cardBackground)
        .cornerRadius(12)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.gray.opacity(0.2), lineWidth: 1))
    }

    // MARK: - Pago de evento

    @ViewBuilder
    private var seccionEvento: some View {
        if let mensaje = vm.mensajeVacioEventos {
            tarjetaMensaje(mensaje)
        } else if let lista = vm.eventos, !lista.isEmpty {
            Menu {
                ForEach(lista) { evento in
                    Button(evento.etiqueta) { vm.elegirEvento(evento) }
                }
            } label: {
                selectorEtiqueta(titulo: "Evento pendiente", valor: vm.eventoSeleccionado?.etiqueta ?? "Selecciona")
            }

            if let ev = vm.eventoSeleccionado {
                VStack(alignment: .leading, spacing: 6) {
                    Text(ev.tituloTexto).font(.system(size: 16, weight: .bold))
                    if let area = ev.areaNombre { Text("Área común: \(area)") }
                    if let fecha = ev.fecha_inicio, !fecha.isEmpty { Text("Fecha: \(fecha) (\(ev.horario))") }
                    if let por = ev.reservado_por, !por.isEmpty { Text("Reservado por: \(por)") }
                    Text("Monto requerido: \(formatoMoneda(ev.monto_requerido?.value ?? 0)) • Resta: \(formatoMoneda(ev.restaValor))")
                        .fontWeight(.semibold)
                }
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color.cardBackground)
                .cornerRadius(12)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.gray.opacity(0.2), lineWidth: 1))
            }
        }
    }

    // MARK: - Campos compartidos

    private var camposCompartidos: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("DATOS DEL PAGO")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.secondary)

            Menu {
                ForEach(vm.metodos) { metodo in
                    Button(metodo.descripcion) { vm.metodoId = metodo.id }
                }
            } label: {
                selectorEtiqueta(
                    titulo: "Método de pago",
                    valor: vm.metodos.first { $0.id == vm.metodoId }?.descripcion ?? "Selecciona"
                )
            }

            HStack {
                Text("Fecha de pago")
                    .font(.system(size: 14))
                Spacer()
                DatePicker("", selection: $vm.fecha, displayedComponents: .date)
                    .labelsHidden()
                    .environment(\.locale, Locale(identifier: "es_MX"))
            }
            .padding(12)
            .background(Color.cardBackground)
            .cornerRadius(10)

            HStack(spacing: 8) {
                TextField("Referencia de pago", text: Binding(
                    get: { vm.referencia },
                    set: {
                        vm.referencia = $0
                        // Si la escribe el usuario, no se sobrescribe con la sugerida.
                        vm.referenciaEditadaManualmente = !$0.trimmingCharacters(in: .whitespaces).isEmpty
                    }
                ))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()

                Button(action: { vm.regenerarReferencia() }) {
                    Image(systemName: "arrow.clockwise")
                        .foregroundColor(.blue)
                }
            }
            .padding(12)
            .background(Color.cardBackground)
            .cornerRadius(10)

            VStack(alignment: .leading, spacing: 6) {
                TextField("Referencia bancaria (opcional)", text: $vm.referenciaBanco)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(Color.cardBackground)
                    .cornerRadius(10)

                if let aviso = vm.alertaReferenciaBanco {
                    Text(aviso)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.orange)
                }
            }

            TextField("Descripción (opcional)", text: $vm.descripcion, axis: .vertical)
                .lineLimit(2...4)
                .padding(12)
                .background(Color.cardBackground)
                .cornerRadius(10)
        }
    }

    // MARK: - Piezas

    private func selectorEtiqueta(titulo: String, valor: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(titulo)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                    .textCase(.uppercase)
                Text(valor)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.primary)
                    .multilineTextAlignment(.leading)
            }
            Spacer()
            Image(systemName: "chevron.down").foregroundColor(.secondary)
        }
        .padding(12)
        .background(Color.cardBackground)
        .cornerRadius(10)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.gray.opacity(0.2), lineWidth: 1))
    }

    private func tarjetaMensaje(_ mensaje: String) -> some View {
        Text(mensaje)
            .font(.system(size: 14))
            .foregroundColor(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(24)
            .background(Color.cardBackground)
            .cornerRadius(12)
    }
}
