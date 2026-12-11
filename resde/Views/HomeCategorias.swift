//
//  HomeCategorias.swift
//  resde
//
//  Barra inferior dinámica por categorías (paridad con Android 1.1.0): Inicio, Finanzas,
//  Mi Hogar, Comunidad y Accesos. Cada categoría muestra los módulos permitidos.
//

import SwiftUI

struct ModuloHome {
    let permiso: String?
    let titulo: String
    let icono: String
}

enum CategoriaHome: String, CaseIterable, Identifiable {
    case inicio, finanzas, hogar, comunidad, accesos

    var id: String { rawValue }

    var titulo: String {
        switch self {
        case .inicio: return "Inicio"
        case .finanzas: return "Finanzas"
        case .hogar: return "Mi Hogar"
        case .comunidad: return "Comunidad"
        case .accesos: return "Accesos"
        }
    }

    var icono: String {
        switch self {
        case .inicio: return "house.fill"
        case .finanzas: return "creditcard.fill"
        case .hogar: return "person.2.fill"
        case .comunidad: return "bubble.left.and.bubble.right.fill"
        case .accesos: return "key.fill"
        }
    }

    var modulos: [ModuloHome] {
        switch self {
        case .inicio:
            return []
        case .finanzas:
            return [
                ModuloHome(permiso: "pago.manage", titulo: "Pagos", icono: "creditcard.fill"),
                ModuloHome(permiso: "pago.manage", titulo: "Mensualidades", icono: "calendar"),
                ModuloHome(permiso: "reporte.view", titulo: "Reportes", icono: "chart.bar.fill"),
                ModuloHome(permiso: "reporte.mapa", titulo: "Mapa Residencial", icono: "map.fill")
            ]
        case .hogar:
            return [
                ModuloHome(permiso: "censo.manage", titulo: "Censo", icono: "person.2.fill"),
                ModuloHome(permiso: "cuentasv.manage", titulo: "Cuentas Vinculadas", icono: "building.2.fill"),
                ModuloHome(permiso: "mascotas.manage", titulo: "Mascotas", icono: "pawprint.fill"),
                ModuloHome(permiso: nil, titulo: "Identificar Mascota", icono: "qrcode.viewfinder"),
                ModuloHome(permiso: "vehiculos.manage", titulo: "Vehículos", icono: "car.fill")
            ]
        case .comunidad:
            return [
                ModuloHome(permiso: "evento.manage", titulo: "Eventos", icono: "calendar"),
                ModuloHome(permiso: "queja.manage", titulo: "Quejas", icono: "exclamationmark.bubble.fill"),
                ModuloHome(permiso: nil, titulo: "Reglamentos", icono: "book.closed.fill"),
                ModuloHome(permiso: nil, titulo: "Avisos", icono: "bell.fill")
            ]
        case .accesos:
            return [
                ModuloHome(permiso: "tarjetas.manage", titulo: "Tarjetas de acceso", icono: "wifi.router.fill"),
                ModuloHome(permiso: "acceso.manage", titulo: "Claves de acceso", icono: "key.fill"),
                ModuloHome(permiso: "acceso.history", titulo: "Historial de accesos", icono: "clock.arrow.circlepath")
            ]
        }
    }

    /// Módulos permitidos: solo cuenta `permissions` (el súper admin NO tiene bypass).
    func modulosPermitidos(_ permissions: [String]) -> [ModuloHome] {
        modulos.filter { $0.permiso == nil || permissions.contains($0.permiso!) }
    }

    /// Pestañas visibles: Inicio, Mi Hogar y Comunidad siempre; Finanzas y Accesos solo con módulos.
    static func visibles(_ permissions: [String]) -> [CategoriaHome] {
        allCases.filter { $0 == .inicio || !$0.modulosPermitidos(permissions).isEmpty }
    }
}

enum ModulosHome {
    /// Permiso requerido por módulo (los públicos no aparecen). Se usa para cerrar un
    /// módulo abierto cuando `/v1/me` le quita el permiso al usuario.
    static let permisoDeModulo: [String: String] = {
        var mapa: [String: String] = [:]
        for categoria in CategoriaHome.allCases {
            for modulo in categoria.modulos {
                if let permiso = modulo.permiso { mapa[modulo.titulo] = permiso }
            }
        }
        return mapa
    }()
}

// MARK: - Destinos de los módulos

struct ModuloDestinoView: View {
    let nombre: String

    var body: some View {
        switch nombre {
        case "Pagos": PagosView()
        case "Mensualidades": MensualidadesView()
        case "Reportes": ReportesView()
        case "Mapa Residencial": MapaResidencialView()
        case "Censo": CensoView()
        case "Cuentas Vinculadas": CuentasView()
        case "Mascotas": MascotasView()
        case "Identificar Mascota": EscanearMascotaView()
        case "Vehículos": VehiculosView()
        case "Eventos": EventosView()
        case "Quejas": QuejasView()
        case "Tarjetas de acceso": TarjetasView()
        case "Claves de acceso": ClavesAccesoView()
        case "Historial de accesos": HistorialAccesosView()
        case "Reglamentos": ReglamentosView()
        case "Avisos": AvisosView()
        default: PagosView()
        }
    }
}

// MARK: - Cuadrícula de una categoría

struct CategoriaGridView: View {
    let categoria: CategoriaHome
    let permissions: [String]

    var body: some View {
        let modulos = categoria.modulosPermitidos(permissions)
        VStack(alignment: .leading, spacing: 12) {
            Text(categoria.titulo)
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(.primary)

            LazyVGrid(columns: [
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8)
            ], spacing: 8) {
                ForEach(modulos, id: \.titulo) { modulo in
                    NavigationLink(value: modulo.titulo) {
                        ModuleCard(title: modulo.titulo, icon: modulo.icono)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Barra inferior

struct HomeTabBar: View {
    let categorias: [CategoriaHome]
    @Binding var seleccion: CategoriaHome

    var body: some View {
        HStack(spacing: 0) {
            ForEach(categorias) { categoria in
                Button(action: { seleccion = categoria }) {
                    VStack(spacing: 4) {
                        Image(systemName: categoria.icono)
                            .font(.system(size: 20))
                        Text(categoria.titulo)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundColor(seleccion == categoria ? Color(red: 0.0, green: 0.4, blue: 0.7) : .secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .background(Color.cardBackground.shadow(color: .black.opacity(0.08), radius: 4, y: -1))
    }
}
