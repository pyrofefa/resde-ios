//
//  HomeView.swift
//  resde
//

import SwiftUI

struct HomeView: View {
    @EnvironmentObject var authService: AuthService
    @State private var cargaInicialHecha = false
    @State private var actualizacion: ActualizacionDisponible?
    @State private var showUbicacionMenu = false
    @State private var showAperturaYTokens = false
    @State private var showAperturaToast = false
    @State private var aperturaToastMensaje = ""
    @State private var showConfirmarLogout = false
    @State private var showPermisosActualizados = false
    @State private var path: [String] = []
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Color.appBackground
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    HomeToolbar(
                        showAperturaYTokens: $showAperturaYTokens,
                        showConfirmarLogout: $showConfirmarLogout,
                        onAbrirAvisos: { path = ["Avisos"] }
                    )

                    ScrollView {
                        HomeContent(showUbicacionMenu: $showUbicacionMenu)
                    }
                    .refreshable {
                        // Revalida sesión y permisos (GET v1/me) sin mostrar la hoja de permisos.
                        await authService.validarSesionActiva(silencioso: true)
                        await authService.refrescarAvisosNoLeidos()
                        if let ubicacionId = authService.ubicacionActualKey {
                            await authService.loadCarouselDataInParallel(ubicacionId: ubicacionId)
                        }
                    }
                }

                if showConfirmarLogout {
                    ConfirmarLogoutOverlay(
                        onCancel: { showConfirmarLogout = false },
                        onConfirm: {
                            showConfirmarLogout = false
                            Task { await authService.cerrarSesion() }
                        }
                    )
                }

                if showAperturaToast {
                    VStack {
                        Spacer()
                        Text(aperturaToastMensaje)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(Color.black.opacity(0.85))
                            .cornerRadius(8)
                            .padding(.bottom, 24)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .abrirNotificacion)) { _ in
                procesarNotificacionPendiente()
            }
            .onAppear {
                // Arranque en frío desde una notificación: primero se enruta (puede cambiar
                // la ubicación) y después se hace la carga inicial.
                procesarNotificacionPendiente()
                Task { await authService.refrescarAvisosNoLeidos() }
                if !cargaInicialHecha, let ubicacionId = authService.ubicacionActualKey {
                    cargaInicialHecha = true
                    Task {
                        await authService.loadCarouselDataInParallel(ubicacionId: ubicacionId)
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .avisoRecibido)) { _ in
                Task { await authService.refrescarAvisosNoLeidos() }
            }
            .onChange(of: scenePhase) { _, fase in
                if fase == .active { Task { await authService.refrescarAvisosNoLeidos() } }
            }
            .onChange(of: path) { anterior, nuevo in
                // Al cerrar un módulo se actualiza el badge.
                if nuevo.count < anterior.count { Task { await authService.refrescarAvisosNoLeidos() } }
            }
            .onChange(of: authService.ubicacionActualKey) { _, nueva in
                if cargaInicialHecha, let ubicacionId = nueva {
                    Task {
                        await authService.loadCarouselDataInParallel(ubicacionId: ubicacionId)
                    }
                }
            }
            .task {
                if let disponible = await UpdateChecker.buscarActualizacion() {
                    actualizacion = disponible
                }
            }
            .alert(
                "Nueva versión disponible",
                isPresented: Binding(
                    get: { actualizacion != nil },
                    set: { if !$0 { actualizacion = nil } }
                ),
                presenting: actualizacion
            ) { disponible in
                Button("Actualizar") { UIApplication.shared.open(disponible.url) }
                Button("Más tarde", role: .cancel) {}
            } message: { disponible in
                Text("Hay una versión nueva (\(disponible.version)). Actualiza para tener las últimas mejoras y correcciones.")
            }
            .onReceive(NotificationCenter.default.publisher(for: .permisosActualizados)) { notification in
                cerrarModulosSinPermiso()
                if notification.userInfo?["mostrarAviso"] as? Bool ?? true {
                    showPermisosActualizados = true
                }
            }
            .sheet(isPresented: $showPermisosActualizados, onDismiss: {
                if let ubicacionId = authService.ubicacionActualKey {
                    Task { await authService.loadCarouselDataInParallel(ubicacionId: ubicacionId) }
                }
            }) {
                PermisosActualizadosSheet(onEntendido: { showPermisosActualizados = false })
                    .presentationDetents([.fraction(0.35)])
                    .presentationDragIndicator(.hidden)
                    .interactiveDismissDisabled()
            }
            .sheet(isPresented: $showAperturaYTokens) {
                AperturaYTokensSheet(
                    ubicacionId: authService.ubicacionActualId,
                    onAperturaResultado: { mensaje in
                        mostrarAperturaToast(mensaje)
                    }
                )
                .environmentObject(authService)
                .presentationDetents([.fraction(0.6), .large])
                .presentationDragIndicator(.hidden)
            }
        }
    }

    /// Destino de cada `data.tipo` y permiso requerido (nil = público).
    private static let rutasNotificacion: [String: (modulo: String, permiso: String?)] = [
        "aviso": ("Avisos", nil),
        "pago_validado": ("Pagos", "pago.manage"),
        "pago_cancelado": ("Pagos", "pago.manage"),
        "pago_por_validar": ("Pagos", "pago.manage"),
        "evento_cancelado": ("Eventos", "evento.manage"),
        "queja_estatus": ("Quejas", "queja.manage"),
        "nueva_queja": ("Quejas", "queja.manage"),
        "reporte_publicado": ("Reportes", "reporte.view"),
        "claves_dispositivos": ("Claves de acceso", "acceso.manage"),
        "clave_acceso_usada": ("Historial de accesos", "acceso.history"),
        "apertura_acceso": ("Historial de accesos", "acceso.history")
    ]

    /// Enruta la notificación tocada: cambia de ubicación si `ubicacion_id` es del usuario y abre
    /// el módulo solo si tiene el permiso. Se consume una sola vez.
    private func procesarNotificacionPendiente() {
        guard let ruta = PushNotificationManager.shared.rutaPendiente else { return }
        PushNotificationManager.shared.rutaPendiente = nil

        // Sin sesión o con push deshabilitado, la notificación se ignora.
        guard authService.isAuthenticated, authService.pushHabilitado else { return }

        // La ubicación se cambia antes de abrir el módulo (el Home se recarga por su cuenta).
        if let ubicacionId = ruta.ubicacionId, authService.user?.ubicaciones[ubicacionId] != nil {
            authService.seleccionarUbicacion(ubicacionId)
        }

        showAperturaYTokens = false
        showPermisosActualizados = false

        guard let destino = Self.rutasNotificacion[ruta.tipo],
              destino.permiso.map({ authService.tienePermiso($0) }) ?? true else {
            // Tipo desconocido o sin permiso: se queda en el Home, sin error.
            path = []
            return
        }
        path = [destino.modulo]
    }

    /// Si el módulo abierto (o alguno de la pila) perdió su permiso, vuelve al Home.
    private func cerrarModulosSinPermiso() {
        let ahora = authService.user?.permissions ?? []
        if path.contains(where: { modulo in
            guard let permiso = ModulesSection.permisoDeModulo[modulo] else { return false }
            return !ahora.contains(permiso)
        }) {
            path = []
        }
    }

    private func mostrarAperturaToast(_ mensaje: String) {
        aperturaToastMensaje = mensaje
        withAnimation {
            showAperturaToast = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            withAnimation {
                showAperturaToast = false
            }
        }
    }

}

// MARK: - HomeContent
struct HomeContent: View {
    @EnvironmentObject var authService: AuthService
    @Binding var showUbicacionMenu: Bool

    var body: some View {
        VStack(spacing: 0) {
            HomeHeader(user: authService.user)
                .padding(16)

            UbicacionCard(
                selectedKey: Binding(
                    get: { authService.ubicacionActualKey ?? "" },
                    set: { authService.seleccionarUbicacion($0) }
                ),
                ubicaciones: authService.user?.ubicaciones ?? [:],
                showMenu: $showUbicacionMenu
            )
            .padding(.horizontal, 16)

            if authService.puedeVerResumen {
                InfoCarousel()
                    .padding(.horizontal, 16)
                    .padding(.top, 16)

                ResumenSection()
                    .padding(.horizontal, 16)
                    .padding(.top, 15)

                PanoramaSection()
                    .padding(.horizontal, 16)
                    .padding(.top, 15)
            }

            ModulesSection(permissions: authService.user?.permissions ?? [])
                .padding(.horizontal, 16)
                .padding(.top, 15)
                .padding(.bottom, 24)
        }
    }
}

// MARK: - HomeToolbar
struct HomeToolbar: View {
    @EnvironmentObject var authService: AuthService
    @Binding var showAperturaYTokens: Bool
    @Binding var showConfirmarLogout: Bool
    let onAbrirAvisos: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text("Resde")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.white)

                Text(Date(), style: .date)
                    .font(.system(size: 14))
                    .foregroundColor(.white)
            }

            Spacer()

            HStack(spacing: 20) {
                // Avisos: sin permiso especial; badge con el conteo de no leídos (tope 99+).
                Button(action: onAbrirAvisos) {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "bell.fill")
                            .font(.system(size: 16))
                            .foregroundColor(.white)
                        if authService.avisosNoLeidos > 0 {
                            Text(authService.avisosNoLeidos > 99 ? "99+" : "\(authService.avisosNoLeidos)")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 4)
                                .frame(minWidth: 16, minHeight: 16)
                                .background(Color.red)
                                .clipShape(Capsule())
                                .offset(x: 10, y: -8)
                        }
                    }
                }

                if authService.puedeAbrirPluma || authService.puedeGenerarCodigo {
                    Button(action: {
                        showAperturaYTokens = true
                    }) {
                        Image(systemName: "key.fill")
                            .font(.system(size: 16))
                            .foregroundColor(.white)
                    }
                }

                Button(action: {
                    showConfirmarLogout = true
                }) {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: 16))
                        .foregroundColor(.white)
                }
            }
        }
        .padding(16)
        .background(Color(red: 0.05, green: 0.2, blue: 0.35))
    }
}

struct AperturaPlumaResponse: Codable {
    let status: String?
    let message: String?
    let call_id: String?
}

struct ConfirmarLogoutOverlay: View {
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                .onTapGesture { onCancel() }

            VStack(alignment: .leading, spacing: 16) {
                Image("logoApp")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 44, height: 44)
                    .cornerRadius(10)

                Text("Cerrar sesión")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.primary)

                Text("¿Seguro que quieres cerrar sesión?")
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)

                HStack {
                    Spacer()
                    Button(action: onCancel) {
                        Text("Cancelar")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.primary)
                    }
                    .padding(.trailing, 16)

                    Button(action: onConfirm) {
                        Text("Cerrar sesión")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.red)
                    }
                }
            }
            .padding(20)
            .background(Color.cardBackground)
            .cornerRadius(12)
            .frame(maxWidth: 320)
            .padding(.horizontal, 32)
        }
    }
}

struct PermisosActualizadosSheet: View {
    let onEntendido: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Capsule()
                .fill(Color.gray.opacity(0.4))
                .frame(width: 40, height: 5)
                .padding(.top, 8)

            Spacer(minLength: 0)

            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                .font(.system(size: 40))
                .foregroundColor(.blue)

            Text("Actualización de Permisos")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(.primary)

            Text("Se han actualizado tus permisos y accesos en el sistema. Refrescando inicio...")
                .font(.system(size: 14))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            Button(action: onEntendido) {
                Text("Entendido")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(14)
                    .background(Color(red: 0.0, green: 0.4, blue: 0.7))
                    .cornerRadius(25)
            }
            .padding(.horizontal, 24)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .background(Color.appBackground)
    }
}

// MARK: - HomeHeader
struct HomeHeader: View {
    let user: AuthData?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Hola, \(user?.name ?? "Usuario") 👋")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(.primary)

                    Text(user?.residencial ?? "Mi Residencial")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.secondary)
                }

                Spacer()
                ResidencialLogo(base64: user?.logo, size: 50)
            }
        }
    }
}

// MARK: - UbicacionCard
struct UbicacionCard: View {
    @Binding var selectedKey: String
    let ubicaciones: [String: String]
    @Binding var showMenu: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "house.fill")
                    .font(.system(size: 16))
                    .foregroundColor(.blue)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Ubicación")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.secondary)
                        .textCase(.uppercase)

                    Text(ubicaciones[selectedKey] ?? "")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.primary)
                }

                Spacer()

                Image(systemName: "chevron.down")
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
                    .rotationEffect(.degrees(showMenu ? 180 : 0))
            }
            .padding(12)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation {
                    showMenu.toggle()
                }
            }

            if showMenu {
                UbicacionMenuContent(
                    selectedKey: $selectedKey,
                    ubicaciones: ubicaciones,
                    showMenu: $showMenu
                )
            }
        }
        .background(Color.cardBackground)
        .cornerRadius(12)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.gray.opacity(0.2), lineWidth: 1))
    }
}

struct UbicacionMenuContent: View {
    @Binding var selectedKey: String
    let ubicaciones: [String: String]
    @Binding var showMenu: Bool

    var body: some View {
        Divider()

        VStack(alignment: .leading, spacing: 0) {
            let sortedUbicaciones = Array(ubicaciones.sorted(by: { $0.key < $1.key }))
            ForEach(sortedUbicaciones.indices, id: \.self) { index in
                let key = sortedUbicaciones[index].key
                let value = sortedUbicaciones[index].value

                Button(action: {
                    selectedKey = key
                    withAnimation {
                        showMenu = false
                    }
                }) {
                    HStack {
                        Text(value)
                            .font(.system(size: 14))
                            .foregroundColor(.primary)

                        Spacer()

                        if selectedKey == key {
                            Image(systemName: "checkmark")
                                .foregroundColor(.blue)
                        }
                    }
                    .padding(12)
                    .contentShape(Rectangle())
                }

                if index < sortedUbicaciones.count - 1 {
                    Divider().padding(.horizontal, 12)
                }
            }
        }
    }
}

// MARK: - InfoCarousel
struct CarouselItem {
    let id: Int
    let title: String
    let value: String
    let subtitle: String
    let description: String
    let backgroundColor: Color
    let titleColor: Color
}

struct InfoCarousel: View {
    @EnvironmentObject var authService: AuthService
    @State private var currentPage = 0
    @State private var dragOffset: CGFloat = 0

    var carouselItems: [CarouselItem] {
        let censo = authService.carouselData.censo
        let mascotas = authService.carouselData.mascotas
        let vehiculos = authService.carouselData.vehiculos?.total_vehiculos ?? 0
        let tarjetas = authService.carouselData.tarjetas?.total_tarjetas ?? 0
        let eventos = authService.carouselData.eventos?.total_eventos ?? 0

        var items: [CarouselItem] = []

        let estadoAdeudos = authService.carouselData.estadoAdeudos?.data
        let alCorriente = (estadoAdeudos?.saldoPendiente ?? 0) <= 0
        let cuotaMonto = estadoAdeudos?.cuotaActualMonto ?? 0
        let cuotaLabel = estadoAdeudos?.cuotaSub ?? ""
        let cuotaTitulo = estadoAdeudos?.cuotaActualLabel?.uppercased()
            ?? "CUOTA DE \((estadoAdeudos?.cuotaActual?.mes ?? "").uppercased())"
        items.append(CarouselItem(
            id: 0,
            title: cuotaTitulo,
            value: String(format: "$%.2f", cuotaMonto),
            subtitle: alCorriente ? "" : "Por pagar",
            description: cuotaLabel,
            backgroundColor: alCorriente ? Color(red: 0.9, green: 0.98, blue: 0.9) : Color.redTint,
            titleColor: alCorriente ? Color.statusSuccess : Color.statusError
        ))

        items.append(CarouselItem(
            id: 1,
            title: "PRÓXIMAS RESERVAS",
            value: String(eventos),
            subtitle: eventos == 0 ? "Sin eventos próximos" : "Eventos programados",
            description: "Ver historial de reservas",
            backgroundColor: Color(red: 0.9, green: 0.95, blue: 1),
            titleColor: Color(red: 0, green: 0.4, blue: 0.9)
        ))

        let totalResidentes = (censo?.numero_residentes ?? 0)
        items.append(CarouselItem(
            id: 2,
            title: "CENSO",
            value: String(totalResidentes),
            subtitle: "Integrantes registrados",
            description: "Res: \(totalResidentes) | May: \(censo?.numero_mayores ?? 0) | Men: \(censo?.numero_menores ?? 0)",
            backgroundColor: Color(red: 1, green: 0.94, blue: 0.88),
            titleColor: Color(red: 1, green: 0.65, blue: 0)
        ))

        items.append(CarouselItem(
            id: 3,
            title: "VEHÍCULOS",
            value: String(vehiculos),
            subtitle: vehiculos == 1 ? "Auto autorizado" : "Autos autorizados",
            description: "Gestionar tags y placas",
            backgroundColor: Color(red: 0.95, green: 0.9, blue: 1),
            titleColor: Color(red: 0.6, green: 0.2, blue: 0.8)
        ))

        let totalMascotas = mascotas?.total_mascotas ?? 0
        items.append(CarouselItem(
            id: 4,
            title: "MASCOTAS",
            value: String(totalMascotas),
            subtitle: totalMascotas == 1 ? "Registrada" : "Registradas",
            description: "Ver reglamento de mascotas",
            backgroundColor: Color(red: 1, green: 0.97, blue: 0.9),
            titleColor: Color(red: 0.8, green: 0.6, blue: 0.2)
        ))

        items.append(CarouselItem(
            id: 5,
            title: "TARJETAS DE ACCESO",
            value: String(tarjetas),
            subtitle: tarjetas == 1 ? "Activa" : "Activas",
            description: "Reportar extravío o daño",
            backgroundColor: Color(red: 0.98, green: 0.96, blue: 0.92),
            titleColor: Color(red: 0.6, green: 0.5, blue: 0.3)
        ))

        return items
    }

    var body: some View {
        if authService.cargandoDatosHome {
            SeccionCargando(logo: authService.user?.logo, height: 200)
        } else {
            contenido
        }
    }

    private var contenido: some View {
        VStack(spacing: 12) {
            GeometryReader { geometry in
                HStack(spacing: 16) {
                    ForEach(carouselItems, id: \.id) { item in
                        CarouselItemCard(item: item)
                            .frame(width: 300)
                    }
                }
                .offset(x: -CGFloat(currentPage) * (300 + 16) + dragOffset, y: 0)
                .animation(.easeOut(duration: 0.3), value: currentPage)
                .gesture(
                    DragGesture()
                        .onChanged { gesture in
                            dragOffset = gesture.translation.width
                        }
                        .onEnded { gesture in
                            let threshold: CGFloat = 50
                            if gesture.translation.width < -threshold && currentPage < carouselItems.count - 1 {
                                currentPage += 1
                            } else if gesture.translation.width > threshold && currentPage > 0 {
                                currentPage -= 1
                            }
                            dragOffset = 0
                        }
                )
                .frame(width: geometry.size.width, alignment: .leading)
            }
            .frame(height: 200)
            .clipped()

            HStack(spacing: 8) {
                ForEach(0..<carouselItems.count, id: \.self) { index in
                    Circle()
                        .fill(index == currentPage ? Color.blue : Color.gray.opacity(0.3))
                        .frame(width: 8, height: 8)
                        .onTapGesture {
                            withAnimation(.easeOut(duration: 0.3)) {
                                currentPage = index
                            }
                        }
                }
            }
        }
    }
}

struct CarouselItemCard: View {
    let item: CarouselItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(item.titleColor)
                .textCase(.uppercase)

            Spacer()

            Text(item.value)
                .font(.system(size: 32, weight: .bold))
                .foregroundColor(item.titleColor)

            if !item.subtitle.isEmpty {
                Text(item.subtitle)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(item.titleColor)
            }

            Text(item.description)
                .font(.system(size: 11))
                .foregroundColor(item.titleColor.opacity(0.7))
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(item.backgroundColor)
        .cornerRadius(12)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.gray.opacity(0.2), lineWidth: 1))
    }
}

// MARK: - ResumenSection
struct ResumenSection: View {
    @EnvironmentObject var authService: AuthService

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("RESUMEN AÑO ACTUAL")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.secondary)
                .textCase(.uppercase)

            if authService.cargandoDatosHome {
                SeccionCargando(logo: authService.user?.logo, height: 150)
            } else {
                ResumenCards(estadoAdeudos: authService.carouselData.estadoAdeudos)
            }
        }
    }
}

struct ResumenCards: View {
    let estadoAdeudos: EstadoAdeudosResponse?

    var body: some View {
        let validado = estadoAdeudos?.data?.validadoMonto ?? estadoAdeudos?.data?.montoValidadoAnio ?? 0
        let parcial = estadoAdeudos?.data?.montoParcial ?? 0
        let pendiente = estadoAdeudos?.data?.montoPendiente ?? 0
        let faltante = estadoAdeudos?.data?.montoFaltante ?? 0
        let validadoCount = estadoAdeudos?.data?.cuotasValidadasCount ?? 0
        let parcialCount = estadoAdeudos?.data?.cuotasParcialesCount ?? 0
        let pendienteCount = estadoAdeudos?.data?.cuotasPendientesCount ?? 0
        let faltanteCount = estadoAdeudos?.data?.cuotasFaltantesCount ?? 0

        VStack(spacing: 12) {
            HStack(spacing: 12) {
                ResumenCardItem(
                    title: "VALIDADO",
                    amount: String(format: "$%.2f", validado),
                    subtitle: estadoAdeudos?.data?.validadoLabel ?? "\(validadoCount) meses cubiertos",
                    backgroundColor: Color(red: 0.9, green: 0.98, blue: 0.9),
                    titleColor: Color.statusSuccess
                )

                ResumenCardItem(
                    title: "PARCIAL",
                    amount: String(format: "$%.2f", parcial),
                    subtitle: estadoAdeudos?.data?.parcialLabel ?? "\(parcialCount) meses incompletos",
                    backgroundColor: Color(red: 0.98, green: 0.94, blue: 0.88),
                    titleColor: Color(red: 1, green: 0.65, blue: 0)
                )
            }

            HStack(spacing: 12) {
                ResumenCardItem(
                    title: "PENDIENTE DE VALIDAR",
                    amount: String(format: "$%.2f", pendiente),
                    subtitle: estadoAdeudos?.data?.pendienteLabel ?? "\(pendienteCount) meses sin validar",
                    backgroundColor: Color(red: 1, green: 0.98, blue: 0.88),
                    titleColor: Color(red: 1, green: 0.8, blue: 0)
                )

                ResumenCardItem(
                    title: "SIN PAGO",
                    amount: String(format: "$%.2f", faltante),
                    subtitle: estadoAdeudos?.data?.faltanteLabel ?? "\(faltanteCount) meses sin registrar",
                    backgroundColor: Color(red: 1, green: 0.9, blue: 0.9),
                    titleColor: Color.statusError
                )
            }
        }
    }
}

struct ResumenCardItem: View {
    let title: String
    let amount: String
    let subtitle: String
    let backgroundColor: Color
    let titleColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(titleColor)
                .textCase(.uppercase)

            Text(amount)
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(titleColor)

            Text(subtitle)
                .font(.system(size: 12))
                .foregroundColor(.black.opacity(0.6))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(backgroundColor)
        .cornerRadius(8)
    }
}

// MARK: - PanoramaSection
struct PanoramaSection: View {
    @EnvironmentObject var authService: AuthService

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("PANORAMA AÑO ACTUAL")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.secondary)
                .textCase(.uppercase)

            if authService.cargandoDatosHome {
                SeccionCargando(logo: authService.user?.logo, height: 120)
            } else {
                PanoramaContent(
                    mesesDetalle: authService.carouselData.estadoAdeudos?.data?.mesesDetalle ?? [],
                    cuotaSub: authService.carouselData.estadoAdeudos?.data?.cuotaSub
                )
            }
        }
    }
}

struct PanoramaContent: View {
    let mesesDetalle: [MesDetalle]
    let cuotaSub: String?
    let months = ["ENE", "FEB", "MAR", "ABR", "MAY", "JUN", "JUL", "AGO", "SEP", "OCT", "NOV", "DIC"]

    func colorForStatus(_ status: String?) -> Color {
        switch status {
        case "validado":
            return Color.statusSuccess
        case "parcial":
            return Color(red: 1, green: 0.65, blue: 0)
        case "pendiente":
            return Color(red: 1, green: 0.8, blue: 0)
        case "faltante":
            return Color.statusError
        case "futuro":
            return Color.gray.opacity(0.5)
        default:
            return Color.gray.opacity(0.5)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(cuotaSub ?? "")
                .font(.system(size: 12))
                .foregroundColor(.secondary)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                ForEach(0..<12, id: \.self) { index in
                    let mesData = mesesDetalle.first(where: { $0.numero == index + 1 })
                    Button(action: {}) {
                        Text(months[index])
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(colorForStatus(mesData?.estatus))
                            .cornerRadius(6)
                    }
                }
            }
        }
        .padding(12)
        .background(Color.cardBackground)
        .cornerRadius(8)
    }
}

// MARK: - ModulesSection
struct ModulesSection: View {
    @EnvironmentObject var authService: AuthService
    let permissions: [String]

    /// Permiso requerido por módulo (los públicos no aparecen). Se usa para cerrar un
    /// módulo abierto cuando `/v1/me` le quita el permiso al usuario.
    static let permisoDeModulo: [String: String] = [
        "Pagos": "pago.manage",
        "Mensualidades": "pago.manage",
        "Reportes": "reporte.view",
        "Mapa Residencial": "reporte.mapa",
        "Censo": "censo.manage",
        "Cuentas Vinculadas": "cuentasv.manage",
        "Mascotas": "mascotas.manage",
        "Vehículos": "vehiculos.manage",
        "Eventos": "evento.manage",
        "Quejas": "queja.manage",
        "Tarjetas de acceso": "tarjetas.manage",
        "Claves de acceso": "acceso.manage",
        "Historial de accesos": "acceso.history"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("MÓDULOS")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.secondary)
                .textCase(.uppercase)

            ModuleSectionGroup(
                title: "PAGOS Y FINANZAS",
                permissions: permissions,
                modules: [
                    ("pago.manage", "Pagos", "creditcard.fill"),
                    ("pago.manage", "Mensualidades", "calendar"),
                    ("reporte.view", "Reportes", "chart.bar.fill"),
                    ("reporte.mapa", "Mapa Residencial", "map.fill")
                ]
            )

            ModuleSectionGroup(
                title: "MI HOGAR",
                permissions: permissions,
                modules: [
                    ("censo.manage", "Censo", "person.2.fill"),
                    ("cuentasv.manage", "Cuentas Vinculadas", "building.2.fill"),
                    ("mascotas.manage", "Mascotas", "pawprint.fill"),
                    (nil, "Identificar Mascota", "qrcode.viewfinder"),
                    ("vehiculos.manage", "Vehículos", "car.fill")
                ]
            )

            ModuleSectionGroup(
                title: "COMUNIDAD",
                permissions: permissions,
                modules: [
                    ("evento.manage", "Eventos", "calendar"),
                    ("queja.manage", "Quejas", "exclamationmark.bubble.fill"),
                    (nil, "Reglamentos", "book.closed.fill"),
                    (nil, "Avisos", "bell.fill")
                ]
            )

            ModuleSectionGroup(
                title: "ACCESOS",
                permissions: permissions,
                modules: [
                    ("tarjetas.manage", "Tarjetas de acceso", "wifi.router.fill"),
                    ("acceso.manage", "Claves de acceso", "key.fill"),
                    ("acceso.history", "Historial de accesos", "clock.arrow.circlepath")
                ]
            )
        }
        .navigationDestination(for: String.self) { moduleName in
            getModuleView(for: moduleName)
        }
    }

    @ViewBuilder
    private func getModuleView(for title: String) -> some View {
        switch title {
        case "Pagos":
            PagosView()
        case "Mensualidades":
            MensualidadesView()
        case "Reportes":
            ReportesView()
        case "Mapa Residencial":
            MapaResidencialView()
        case "Censo":
            CensoView()
        case "Cuentas Vinculadas":
            CuentasView()
        case "Mascotas":
            MascotasView()
        case "Identificar Mascota":
            EscanearMascotaView()
        case "Vehículos":
            VehiculosView()
        case "Eventos":
            EventosView()
        case "Quejas":
            QuejasView()
        case "Tarjetas de acceso":
            TarjetasView()
        case "Claves de acceso":
            ClavesAccesoView()
        case "Historial de accesos":
            HistorialAccesosView()
        case "Reglamentos":
            ReglamentosView()
        case "Avisos":
            AvisosView()
        default:
            PagosView()
        }
    }
}

struct ModuleSectionGroup: View {
    let title: String
    let permissions: [String]
    let modules: [(permission: String?, title: String, icon: String)]

    var visibleModules: [(String, String)] {
        modules.compactMap { module in
            // Solo cuenta `permissions`: el súper admin NO tiene bypass en la app móvil.
            if module.permission == nil || permissions.contains(module.permission!) {
                return (module.title, module.icon)
            }
            return nil
        }
    }

    var body: some View {
        if !visibleModules.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.blue)
                    .textCase(.uppercase)

                LazyVGrid(columns: [
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8)
                ], spacing: 8) {
                    ForEach(visibleModules, id: \.0) { module in
                        NavigationLink(value: module.0) {
                            ModuleCard(title: module.0, icon: module.1)
                        }
                    }
                }
            }
        }
    }
}

struct ModuleCard: View {
    let title: String
    let icon: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 24))
                .foregroundColor(.blue)

            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 100)
        .background(Color.cardBackground)
        .cornerRadius(12)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.gray.opacity(0.2), lineWidth: 1))
    }
}

#Preview {
    HomeView()
        .environmentObject(AuthService(mockData: true))
}
