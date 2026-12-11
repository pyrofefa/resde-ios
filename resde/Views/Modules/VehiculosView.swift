import SwiftUI

private let azulBarra = Color(red: 0.05, green: 0.2, blue: 0.35)
private let azulBoton = Color(red: 0.0, green: 0.4, blue: 0.7)

/// Estado de presentación del formulario (nil = alta).
private struct FormularioVehiculo: Identifiable {
    let id = UUID()
    let vehiculo: VehiculoItem?
}

struct VehiculosView: View {
    @Environment(\.dismiss) var dismiss
    @StateObject private var viewModel = VehiculosViewModel()
    @EnvironmentObject var authService: AuthService

    @State private var formulario: FormularioVehiculo?
    @State private var vehiculoPorBorrar: VehiculoItem?

    private var ubicaciones: [(id: String, nombre: String)] {
        (authService.user?.ubicaciones ?? [:]).sorted { $0.key < $1.key }.map { (id: $0.key, nombre: $0.value) }
    }

    private var ubicacionId: Int { authService.ubicacionActualId ?? -1 }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                encabezado

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        selectorUbicacion

                        HStack(spacing: 6) {
                            Text("VEHÍCULOS REGISTRADOS")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.secondary)
                            Text("(\(viewModel.vehiculos.count))")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.blue)
                        }
                        .padding(.horizontal, 16)

                        if viewModel.showError {
                            HStack(spacing: 12) {
                                Image(systemName: "exclamationmark.circle.fill").foregroundColor(.red)
                                Text(viewModel.errorMessage)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(.red)
                                Spacer()
                            }
                            .padding(12)
                            .background(Color.red.opacity(0.1))
                            .cornerRadius(8)
                            .padding(.horizontal, 16)
                        }

                        if viewModel.vehiculos.isEmpty && !viewModel.isLoading {
                            estadoVacio
                        } else {
                            VStack(spacing: 12) {
                                ForEach(viewModel.vehiculos) { vehiculo in
                                    tarjeta(vehiculo)
                                }
                            }
                            .padding(.horizontal, 16)
                            .opacity(viewModel.isLoading ? 0.3 : 1)
                        }
                    }
                    .padding(.vertical, 16)
                }
                .refreshable { await recargar(silencioso: true) }

                Button(action: { formulario = FormularioVehiculo(vehiculo: nil) }) {
                    HStack(spacing: 8) {
                        Image(systemName: "plus")
                        Text("Agregar Vehículo")
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(14)
                    .background(azulBoton)
                    .cornerRadius(14)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.appBackground)
            }
            .background(Color.appBackground)

            if viewModel.isLoading || viewModel.isDeleting {
                ProgressView().scaleEffect(1.4)
            }

            VStack {
                Spacer()
                if viewModel.showSuccessToast {
                    SuccessToast(message: viewModel.successMessage)
                        .padding(.bottom, 70)
                }
            }
        }
        .navigationBarBackButtonHidden()
        .task { await recargar() }
        .fullScreenCover(item: $formulario) { formulario in
            VehiculoFormView(
                ubicacionId: ubicacionId,
                editando: formulario.vehiculo,
                onGuardado: { mensaje in
                    viewModel.mostrarToast(mensaje)
                    Task { await recargar() }
                }
            )
            .environmentObject(authService)
        }
        .alert("Dar de baja vehículo", isPresented: Binding(
            get: { vehiculoPorBorrar != nil },
            set: { if !$0 { vehiculoPorBorrar = nil } }
        )) {
            Button("Cancelar", role: .cancel) { vehiculoPorBorrar = nil }
            Button("Sí, dar de baja", role: .destructive) {
                if let v = vehiculoPorBorrar { Task { await viewModel.darDeBaja(v) } }
                vehiculoPorBorrar = nil
            }
        } message: {
            Text("¿Estás seguro de dar de baja el vehículo \(vehiculoPorBorrar?.descripcionBaja ?? "")?")
        }
    }

    private func recargar(silencioso: Bool = false) async {
        guard ubicacionId > 0 else { return }
        await viewModel.loadVehiculos(ubicacionId: ubicacionId, silencioso: silencioso)
    }

    // MARK: Componentes

    private var encabezado: some View {
        HStack {
            Button(action: { dismiss() }) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
            }
            Text("Vehículos")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)
            Spacer()
        }
        .padding(16)
        .background(azulBarra)
    }

    @ViewBuilder
    private var selectorUbicacion: some View {
        let contenido = HStack(spacing: 12) {
            Image(systemName: "house.fill")
                .font(.system(size: 20))
                .foregroundColor(.blue)
            VStack(alignment: .leading, spacing: 4) {
                Text("Ubicación")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                    .textCase(.uppercase)
                Text(authService.ubicacionActualNombre ?? "N/A")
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
        .padding(.horizontal, 16)

        if ubicaciones.count > 1 {
            Menu {
                ForEach(ubicaciones, id: \.id) { ubicacion in
                    Button(ubicacion.nombre) {
                        authService.seleccionarUbicacion(ubicacion.id)
                        Task { await recargar() }
                    }
                }
            } label: { contenido }
        } else {
            contenido
        }
    }

    private var estadoVacio: some View {
        VStack(spacing: 12) {
            Image(systemName: "car.fill")
                .font(.system(size: 44))
                .foregroundColor(.gray.opacity(0.5))
            Text("No hay vehículos registrados")
                .font(.system(size: 17, weight: .semibold))
            Text("Agrega los vehículos asociados a esta ubicación usando el botón inferior.")
                .font(.system(size: 14))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .padding(.horizontal, 32)
    }

    private func tarjeta(_ vehiculo: VehiculoItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(vehiculo.placa.isEmpty ? "Sin placa" : vehiculo.placa)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.primary)
                    Text(vehiculo.tipoNombre)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.blue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.blue.opacity(0.12))
                        .cornerRadius(8)
                }
                Text(vehiculo.detalle)
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
                if let propietario = vehiculo.propietario, !propietario.isEmpty {
                    Text("Propietario: \(propietario)")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
            }
            Spacer()
            Button(action: { vehiculoPorBorrar = vehiculo }) {
                Image(systemName: "trash")
                    .font(.system(size: 16))
                    .foregroundColor(.red)
                    .padding(8)
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(Color.cardBackground)
        .cornerRadius(12)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.gray.opacity(0.2), lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture {
            formulario = FormularioVehiculo(vehiculo: vehiculo)
        }
    }
}

// MARK: - Formulario

struct VehiculoFormView: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var authService: AuthService
    @StateObject private var vm: VehiculoFormViewModel
    let onGuardado: (String) -> Void

    init(ubicacionId: Int, editando: VehiculoItem?, onGuardado: @escaping (String) -> Void) {
        _vm = StateObject(wrappedValue: VehiculoFormViewModel(ubicacionId: ubicacionId, editando: editando))
        self.onGuardado = onGuardado
    }

    private var ubicaciones: [(id: String, nombre: String)] {
        (authService.user?.ubicaciones ?? [:]).sorted { $0.key < $1.key }.map { (id: $0.key, nombre: $0.value) }
    }

    private var ubicacionNombre: String {
        authService.user?.ubicaciones[String(vm.ubicacionId)] ?? authService.ubicacionActualNombre ?? "N/A"
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                HStack {
                    Button(action: { dismiss() }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.white)
                    }
                    Text(vm.esEdicion ? "Editar Vehículo" : "Agregar Vehículo")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.white)
                    Spacer()
                }
                .padding(16)
                .background(azulBarra)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ubicacionCampo

                        // Tipo (obligatorio)
                        selector(titulo: "Tipo", valor: vm.catalogos.tipos.first { $0.id == vm.tipoId }?.descripcion ?? "Automóvil") {
                            ForEach(vm.catalogos.tipos) { tipo in
                                Button(tipo.descripcion) { vm.tipoId = tipo.id }
                            }
                        }

                        // Placa (obligatoria)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Placa")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.secondary)
                            TextField("Placa", text: $vm.placa)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .modifier(CampoTexto(error: vm.errorPlaca != nil))
                                .onChange(of: vm.placa) { _, _ in vm.errorPlaca = nil }
                            if let error = vm.errorPlaca {
                                Text(error)
                                    .font(.system(size: 12))
                                    .foregroundColor(.red)
                            }
                        }

                        selector(titulo: "Marca", valor: vm.catalogos.marcas.first { $0.id == vm.marcaId }?.descripcion ?? "Selecciona") {
                            Button("Selecciona") { vm.marcaId = nil }
                            ForEach(vm.catalogos.marcas) { marca in
                                Button(marca.descripcion) { vm.marcaId = marca.id }
                            }
                        }

                        campoTexto("Modelo", texto: $vm.modelo)

                        selector(titulo: "Año", valor: vm.anio.map(String.init) ?? "Selecciona") {
                            Button("Selecciona") { vm.anio = nil }
                            ForEach(vm.anios, id: \.self) { anio in
                                Button(String(anio)) { vm.anio = anio }
                            }
                        }

                        campoTexto("Color", texto: $vm.color)

                        selector(titulo: "Propietario", valor: vm.catalogos.residentes.first { $0.id == vm.residenteId }?.nombre ?? "Sin asignar") {
                            Button("Sin asignar") { vm.residenteId = nil }
                            ForEach(vm.catalogos.residentes) { residente in
                                Button(residente.nombre) { vm.residenteId = residente.id }
                            }
                        }

                        if let error = vm.errorMessage {
                            HStack(spacing: 12) {
                                Image(systemName: "exclamationmark.circle.fill").foregroundColor(.red)
                                Text(error)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(.red)
                                Spacer()
                            }
                            .padding(12)
                            .background(Color.red.opacity(0.1))
                            .cornerRadius(8)
                        }
                    }
                    .padding(16)
                }
                .scrollDismissesKeyboard(.interactively)

                Button(action: guardar) {
                    HStack(spacing: 8) {
                        if vm.isSaving {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: vm.esEdicion ? "square.and.arrow.down.fill" : "plus")
                        }
                        Text(vm.esEdicion ? "Guardar" : "Agregar")
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(14)
                    .background(azulBoton)
                    .cornerRadius(14)
                }
                .disabled(vm.isSaving)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color.appBackground)

            if vm.isLoading { ProgressView().scaleEffect(1.4) }
        }
        .task { await vm.cargarCatalogos() }
    }

    private func guardar() {
        Task {
            if let mensaje = await vm.guardar() {
                onGuardado(mensaje)
                dismiss()
            }
        }
    }

    // MARK: Piezas

    @ViewBuilder
    private var ubicacionCampo: some View {
        let contenido = HStack(spacing: 12) {
            Image(systemName: "house.fill").foregroundColor(.blue)
            VStack(alignment: .leading, spacing: 2) {
                Text("UBICACIÓN")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                Text(ubicacionNombre)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.primary)
            }
            Spacer()
            if !vm.esEdicion && ubicaciones.count > 1 {
                Image(systemName: "chevron.down").foregroundColor(.secondary)
            }
        }
        .padding(14)
        .background(Color.cardBackground)
        .cornerRadius(12)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.gray.opacity(0.2), lineWidth: 1))

        // En edición la ubicación queda bloqueada.
        if !vm.esEdicion && ubicaciones.count > 1 {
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

    private func selector<Opciones: View>(titulo: String, valor: String, @ViewBuilder opciones: () -> Opciones) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(titulo)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.secondary)
            Menu {
                opciones()
            } label: {
                HStack {
                    Text(valor)
                        .font(.system(size: 16))
                        .foregroundColor(.primary)
                    Spacer()
                    Image(systemName: "chevron.down").foregroundColor(.blue)
                }
                .padding(12)
                .background(Color.cardBackground)
                .cornerRadius(8)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.gray.opacity(0.3), lineWidth: 1))
            }
        }
    }

    private func campoTexto(_ titulo: String, texto: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(titulo)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.secondary)
            TextField(titulo, text: texto)
                .modifier(CampoTexto(error: false))
        }
    }
}

private struct CampoTexto: ViewModifier {
    let error: Bool
    func body(content: Content) -> some View {
        content
            .font(.system(size: 16))
            .padding(12)
            .background(Color.cardBackground)
            .cornerRadius(8)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(error ? Color.red : Color.gray.opacity(0.3), lineWidth: 1))
    }
}

#Preview {
    VehiculosView()
        .environmentObject(AuthService(mockData: true))
}
