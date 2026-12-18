//
//  AvisosView.swift
//  resde
//

import SwiftUI

struct AvisosView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var authService: AuthService
    @StateObject private var viewModel = AvisosViewModel()
    @State private var avisoSeleccionado: AvisoItem?
    @State private var confirmarLeerTodos = false

    var body: some View {
        VStack(spacing: 0) {
            header

            filtros
                .padding(.horizontal, 16)
                .padding(.top, 12)

            if viewModel.totalNoLeidos > 0 {
                HStack {
                    Spacer()
                    Button("Marcar todos como vistos") { confirmarLeerTodos = true }
                        .font(.system(size: 13, weight: .semibold))
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }

            contenido
        }
        .background(Color.appBackground)
        .navigationBarBackButtonHidden()
        .task { await viewModel.cargar(authService: authService) }
        .onChange(of: viewModel.soloNoLeidos) { _, _ in
            Task { await viewModel.cargar(authService: authService) }
        }
        .alert(
            "Marcar todos como vistos",
            isPresented: $confirmarLeerTodos
        ) {
            Button("Cancelar", role: .cancel) {}
            Button("Marcar") {
                Task { _ = await viewModel.marcarTodos(authService: authService) }
            }
        } message: {
            Text("¿Deseas marcar los \(viewModel.totalNoLeidos) aviso(s) pendientes como vistos?")
        }
        .sheet(item: $avisoSeleccionado) { aviso in
            AvisoDetalleSheet(aviso: aviso)
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: - Partes

    private var header: some View {
        HStack {
            Button(action: { dismiss() }) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
            }
            Text("Avisos")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)
            Spacer()
        }
        .padding(16)
        .background(Color(red: 0.05, green: 0.2, blue: 0.35))
    }

    private var filtros: some View {
        HStack(spacing: 8) {
            chip("Todos", activo: !viewModel.soloNoLeidos) { viewModel.soloNoLeidos = false }
            chip(
                viewModel.totalNoLeidos > 0 ? "No leídos (\(viewModel.totalNoLeidos))" : "No leídos",
                activo: viewModel.soloNoLeidos
            ) { viewModel.soloNoLeidos = true }
            Spacer()
        }
    }

    private func chip(_ titulo: String, activo: Bool, accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Text(titulo)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(activo ? .white : .blue)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(activo ? Color.blue : Color.blue.opacity(0.1))
                .clipShape(Capsule())
        }
    }

    @ViewBuilder
    private var contenido: some View {
        if viewModel.isLoading && viewModel.avisos.isEmpty {
            Spacer()
            ProgressView()
            Spacer()
        } else {
            ScrollView {
                VStack(spacing: 12) {
                    if let error = viewModel.errorMessage {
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
                    } else if viewModel.avisos.isEmpty {
                        estadoVacio
                    } else {
                        ForEach(viewModel.avisos) { aviso in
                            AvisoCard(aviso: aviso)
                                .onTapGesture { abrir(aviso) }
                        }
                    }
                }
                .padding(16)
            }
            .refreshable { await viewModel.cargar(authService: authService) }
        }
    }

    private var estadoVacio: some View {
        VStack(spacing: 6) {
            Image(systemName: viewModel.soloNoLeidos ? "checkmark.circle" : "bell.slash")
                .font(.system(size: 36))
                .foregroundColor(.secondary)
            Text(viewModel.soloNoLeidos ? "Todo al día" : "Sin avisos")
                .font(.system(size: 17, weight: .bold))
            Text(viewModel.soloNoLeidos
                 ? "No tienes avisos pendientes por leer."
                 : "No tienes avisos registrados por el momento.")
                .font(.system(size: 14))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    /// Abre el detalle con el estado actual y, si no estaba visto, lo marca como leído.
    private func abrir(_ aviso: AvisoItem) {
        avisoSeleccionado = aviso
        if !aviso.leido {
            Task { await viewModel.marcarLeido(aviso, authService: authService) }
        }
    }
}

// MARK: - Tarjeta

private struct AvisoCard: View {
    let aviso: AvisoItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "bell.fill")
                .font(.system(size: 18))
                .foregroundColor(aviso.leido ? .gray : .blue)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if !aviso.leido {
                        Circle().fill(Color.blue).frame(width: 8, height: 8)
                    }
                    Text(aviso.leido ? "Visto" : "Nuevo")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(aviso.leido ? .green : .blue)
                    Spacer()
                    if let fecha = aviso.createdFormato {
                        Text(fecha)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }

                Text(aviso.mensaje)
                    .font(.system(size: 15, weight: aviso.leido ? .regular : .bold))
                    .foregroundColor(.primary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)

                if aviso.leido, let visto = aviso.fechaLeidoFormato, !visto.isEmpty {
                    Text("Visto el \(visto)")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground)
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(aviso.leido ? Color.gray.opacity(0.3) : Color.blue,
                        lineWidth: aviso.leido ? 1 : 1.5)
        )
        .contentShape(Rectangle())
    }
}

// MARK: - Detalle

private struct AvisoDetalleSheet: View {
    let aviso: AvisoItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Aviso")
                    .font(.system(size: 18, weight: .bold))
                Spacer()
                Button("Cerrar") { dismiss() }
            }

            ScrollView {
                Text(aviso.mensaje)
                    .font(.system(size: 16))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 4) {
                if let publicado = aviso.createdFormato {
                    Text("Publicado: \(publicado)")
                }
                if let visto = aviso.fechaLeidoFormato, !visto.isEmpty {
                    Text("Visto: \(visto)")
                }
            }
            .font(.system(size: 13))
            .foregroundColor(.secondary)
        }
        .padding(20)
    }
}
