# Sprint: Paridad iOS ↔ Android 1.1.0

**Referencia:** `ESPECIFICACION_FUNCIONAL_IOS.md` (Android 1.1.0, `versionCode = 8`).
**Base iOS:** rama `develop` con el sprint 1.0.7 (H1–H10) ya implementado.
**Estimación:** puntos de historia (1 ≈ medio día).

## Objetivo del sprint
Cerrar la brecha con Android 1.1.0: permisos estrictos sin bypass de súper admin, sesión y push controlados por `/v1/me` y `push_habilitado`, módulo de Avisos, registro de pagos, Vehículos con N unidades, barra inferior dinámica y accesos por Siri/Atajos.

## Definición de terminado (DoD, aplica a todas las historias)
- Compila sin warnings nuevos; target iOS 17+.
- Textos, payloads y endpoints coinciden con la especificación (no se inventan textos).
- Errores de red/servidor muestran diálogo o toast con el mensaje real del servidor; nunca pantalla en blanco ni crash.
- Probado en iPhone físico (obligatorio para push, Siri y Atajos).
- Probado con un residente, un vinculado con pocos permisos y un súper admin (que **no** debe tener bypass).
- Se actualiza la lista de regresión (`PRUEBAS_REGRESION_PARIDAD_ANDROID.md`) con los casos nuevos.
- PR a `main` desde `develop` con descripción de cambios.

---

## Resumen del backlog

| # | Historia | Prioridad | Pts |
|---|---|---|---|
| H1 | Permisos estrictos (sin bypass de súper admin) | Alta | 2 |
| H2 | Sesión: `/v1/me`, 401 y 403 de sesión revocada | Alta | 5 |
| H3 | Push condicionado a `push_habilitado` + registro/baja de token | Alta | 5 |
| H4 | Enrutamiento de notificaciones por `data.tipo` | Alta | 5 |
| H5 | Avisos y Comunicados | Alta | 8 |
| H6 | Registrar pagos (mensual, anual, evento) | Alta | 13 |
| H7 | Vehículos con N unidades | Media | 8 |
| H8 | Barra inferior dinámica por categorías | Media | 8 |
| H9 | Siri, Atajos y Quick Actions para abrir la pluma | Media | 8 |
| H10 | Ajustes menores de paridad | Baja | 5 |
| | **Total** | | **67** |

Orden recomendado: H1 → H2 → H3 → H4 (base de sesión y push) → H5 → H6 → H7 → H8 → H9 → H10.
Si no alcanza: H1–H5 es el núcleo (25 pts); H6 es el corte siguiente.

---

## H1 · Permisos estrictos (sin bypass de súper admin)
**Contexto:** la spec indica que `is_super_admin` no otorga permisos en la app móvil; todo se valida con `usuario.permissions`. Hoy iOS lo ignora en `AuthService.tienePermiso` y en los filtros de módulos de `HomeView`.

**Criterios de aceptación**
1. Un usuario con `is_super_admin = true` y `permissions = []` no ve ningún módulo con permiso, ni el botón de apertura, ni el resumen del Home.
2. `tienePermiso` solo devuelve `true` si el código está en `permissions`.
3. Los módulos públicos (Identificar Mascota, Reglamentos, Avisos) se ven siempre.
4. `reporte.resumen`, `pago.create`, `acceso.open` y `acceso.create` se validan solo contra `permissions`.
5. El campo `is_super_admin` se sigue decodificando (compatibilidad JSON) pero no se usa para decidir visibilidad.

**Escenario de prueba:** súper admin sin permisos → Home muestra "Usa el menú inferior para acceder a tus módulos disponibles." y solo los módulos públicos.

---

## H2 · Sesión: `/v1/me`, 401 y 403 de sesión revocada
**Criterios de aceptación**
1. `GET v1/me` se ejecuta al volver la app a primer plano y en el pull-to-refresh del Home.
2. Si responde 403 con `status` ∈ {`rol_no_permitido`, `sin_permiso`, `desactivado`} o `success == false`: se hace `DELETE v1/devices/token` (timeout ~3.5 s), se limpia la sesión y se vuelve al Login mostrando `message`/`msj` (fallback: "La residencial no tiene permiso de uso de la app.").
3. Cualquier endpoint `/api/v1/*` (excepto `login` y `me`) con 403 y esos mismos `status` cierra sesión con el mensaje del servidor (fallback: "No cuentas con permisos para acceder a la aplicación.").
4. Un 403 **sin** esos `status` NO cierra sesión; se muestra el mensaje del servidor en la pantalla actual.
5. 401 sigue cerrando sesión con el mensaje del servidor (fallback ya existente); no se duplican redirecciones con peticiones paralelas.
6. Si `/v1/me` trae cambios en `permissions`, `ubicaciones` o `roles`: se actualiza la UI, se recarga el Home, se cierra el módulo abierto que perdió permiso y se muestra la hoja "Actualización de Permisos" (no en refresh silencioso).
7. Si la ubicación activa ya no existe en `ubicaciones`, se selecciona la primera.
8. `PermisosActualizadosSheet` **no** se dispara por cambios solo de `push_habilitado`.

---

## H3 · Push condicionado a `push_habilitado`
**Contexto:** hoy iOS pide permiso y registra token siempre. La spec lo condiciona a `push_habilitado`, evita duplicados y pide baja ordenada.

**Criterios de aceptación**
1. `push_habilitado` se decodifica en login y `/v1/me` (default `false`) y se persiste en `usuario`.
2. El permiso de notificaciones **no** se pide en la pantalla de Login ni si `push_habilitado == false`.
3. Con sesión activa y `push_habilitado == true`: se pide permiso y se hace `POST v1/devices/token` con `token`, `plataforma: "ios"`, `modelo_dispositivo`, `app_version`.
4. En login exitoso con `push_habilitado == true` se registra el token (forzado) de forma que no se cancele al cerrar el Login; si es `false`, `fcmTokenRegistrado = nil`.
5. Si el token coincide con `fcmTokenRegistrado` y no se fuerza, no se repite la llamada. Se guarda tras `success == true`.
6. Si `/v1/me` cambia `push_habilitado` de `false` a `true`: pide permiso y registra. De `true` a `false`: `DELETE v1/devices/token` con `{ "token": ... }`. Sin abrir hoja de permisos.
7. En logout manual o forzado (403 de H2), `DELETE v1/devices/token` va **antes** de limpiar la sesión, con timeout ~3.5 s; si falla la red, el logout continúa.
8. `limpiarSesion()` borra `fcmTokenRegistrado`.
9. Una notificación recibida con `!logueo` o `push_habilitado != true` se ignora.

**Requiere iPhone físico y Push Notifications activo en App ID/perfil, y la clave `.p8` en el backend.**

---

## H4 · Enrutamiento de notificaciones por `data.tipo`
**Criterios de aceptación**
1. Al tocar una notificación (app abierta, en segundo plano o cerrada) se abre el módulo según la tabla, **solo si el usuario tiene el permiso**:

| `tipo` | Módulo | Permiso |
|---|---|---|
| `aviso` | Avisos | público |
| `pago_validado`, `pago_cancelado`, `pago_por_validar` | Pagos | `pago.manage` |
| `evento_cancelado` | Eventos | `evento.manage` |
| `queja_estatus`, `nueva_queja` | Quejas | `queja.manage` |
| `reporte_publicado` | Reportes | `reporte.view` |
| `claves_dispositivos` | Claves de acceso | `acceso.manage` |
| `clave_acceso_usada`, `apertura_acceso` | Historial de accesos | `acceso.history` |

2. Sin permiso o con `tipo` desconocido: se abre el Home sin error.
3. Si llega `ubicacion_id` que pertenece a `usuario.ubicaciones`, se cambia la ubicación activa, se actualiza la cabecera y se recarga el Home antes de abrir el módulo.
4. App cerrada: tras el splash se reenvía `tipo` y `ubicacion_id` al Home si hay sesión.
5. No se duplican pantallas ni se reprocesa el mismo payload.
6. En primer plano, una notificación `tipo == "aviso"` refresca el badge de Avisos (`GET v1/avisos/no-leidos`).
7. Categorías/canales según `tipo`: avisos; pagos y reportes; accesos y pluma; generales (el mapeo se conserva en el payload local para el título del banner).

---

## H5 · Avisos y Comunicados
**Criterios de aceptación**
1. Campana con badge siempre visible en la barra superior del Home (sin permiso). Badge numérico rojo con tope `99+`, oculto en `0`.
2. El conteo (`GET v1/avisos/no-leidos`) se refresca al abrir el Home, al volver a primer plano, en pull-to-refresh, al cerrar cualquier módulo y al recibir un aviso en primer plano.
3. Avisos también aparece en Comunidad (módulo público).
4. Listado con `GET v1/avisos?per_page=50` (y `solo_no_leidos=1` con el filtro "No leídos"); pull-to-refresh.
5. Chips "Todos" y "No leídos" (con "No leídos (N)" cuando `no_leidos > 0`).
6. "Marcar todos como vistos" visible solo con `no_leidos > 0`; confirma "¿Deseas marcar los N aviso(s) pendientes como vistos?" y llama `POST v1/avisos/leer-todos`.
7. Tarjeta no leída: punto, etiqueta "Nuevo", texto en negrita, borde de color primario. Leída: sin punto, "Visto" en verde, "Visto el {fecha_leido_formato}".
8. Al tocar una tarjeta se abre el detalle con el texto completo, "Publicado: {created_formato}" y "Visto: {fecha_leido_formato}" si existe.
9. Si el aviso estaba sin leer: `POST v1/avisos/{id}/leer`; en filtro "No leídos" se quita de la lista, en "Todos" cambia a leído; baja el contador y el badge.
10. Estados vacíos: "Todo al día / No tienes avisos pendientes por leer." (No leídos) y "Sin avisos / No tienes avisos registrados por el momento." (Todos).

---

## H6 · Registrar pagos (mensual, anual, evento)
**Criterios de aceptación**
1. En Pagos, botón "Registrar Pago" visible solo con `pago.create`; abre la pantalla con la ubicación filtrada (si > 0) o la activa; al guardar con éxito se recarga el listado anual.
2. Selector de ubicación (editable si hay más de una); al cambiarla se reinician selecciones y se vuelve a consultar la pestaña activa.
3. **Cuota mensual:** `GET v1/pagos/mantenimiento/datos`; chips de años; solo meses `seleccionable == true`; al marcar un mes `abono = resta`; el abono se edita con `0 < monto <= resta` (2 decimales) y el mensaje "El abono no puede superar el saldo pendiente ({resta})"; "Limpiar selección"; contador y total en vivo. Envío `POST v1/pagos/mantenimiento` con `pagos[]`.
4. **Cuota anual:** `GET v1/pagos/anual/datos`; selector de años ("{anio} (Disponible)" o su estatus); muestra tarifa con descuento y regular cuando aplica; si no está disponible muestra `motivo` en rojo y total `$0.00`. Envío `POST v1/pagos/anual`.
5. **Evento:** `GET v1/pagos/eventos/pendientes`; selector y tarjeta con área, fecha, horario o "Todo el día", reservó, monto y saldo. Envío `POST v1/pagos/evento`.
6. Método de pago obligatorio (con fallback `GET v1/pagos/catalogos`); fecha obligatoria `YYYY-MM-DD`, por defecto hoy.
7. Referencia sugerida por `GET v1/pagos/sugerir-referencia` (según tipo); si el usuario la edita se respeta; botón para regenerarla.
8. `referencia_banco`: con ≥ 4 caracteres y debounce de 500 ms consulta `GET v1/pagos/verificar-referencia-banco`; si `existe`, banner **no bloqueante**: "Aviso: esta referencia bancaria ya aparece en {N} pago(s) registrado(s). Puedes continuar si corresponde a un pago conjunto."
9. Diálogo de confirmación con ubicación, tipo, método, fecha, referencias, desglose y total antes de enviar.
10. Éxito: diálogo no cancelable con folio, referencia, monto y estatus; al cerrar vuelve a Pagos recargado.
11. Errores del servidor se muestran con su mensaje; los botones se deshabilitan mientras se envía.
12. Montos con formato `$12,450.00`.

---

## H7 · Vehículos con N unidades
**Contexto:** iOS usa `vehiculos/reload` con 4 vehículos fijos; la spec pide CRUD dinámico.

**Criterios de aceptación**
1. Listado con `GET v1/vehiculos/lista?ubicacion_id=` y pull-to-refresh; selector de ubicación si hay más de una.
2. Tarjeta: placa ("Sin placa" si vacía), badge de tipo, "{marca} {modelo} {anio} • {color}" o "Sin detalles adicionales", "Propietario: {nombre}" (oculto si es nulo) y botón de baja.
3. Contador `(N)` y estado vacío cuando `N == 0`.
4. "Agregar Vehículo" abre el formulario de alta; tocar una tarjeta abre edición (ubicación bloqueada).
5. Formulario: placa obligatoria (se normaliza: sin espacios, puntos ni guiones, en mayúsculas), tipo obligatorio (default Automóvil) y marca, modelo, año (`AñoActual+1` a `1950`), color y propietario opcionales ("Selecciona" / "Sin asignar" → `null`).
6. Catálogos de `vehiculos/lista`, con fallback a `GET v1/vehiculos/catalogos`: 1 Automóvil, 2 Camioneta, 3 Motocicleta, 4 Otro.
7. En alta, al cambiar de ubicación se limpia el propietario y se recargan los residentes.
8. Alta `POST v1/vehiculos/registrar`; edición `POST v1/vehiculos/editar` (con `id`); éxito → toast y recarga del listado.
9. Baja: confirma "¿Estás seguro de dar de baja el vehículo {placa - marca - modelo}?" y llama `POST v1/vehiculos/baja` con `{ "id": … }`; quita el elemento y actualiza contador/estado vacío.

---

## H8 · Barra inferior dinámica por categorías
**Criterios de aceptación**
1. Barra inferior con hasta 5 pestañas: Inicio, Finanzas, Mi Hogar, Comunidad, Accesos.
2. Inicio muestra el dashboard; las otras 4 muestran una cuadrícula de 2 columnas con los módulos permitidos de su categoría, con pull-to-refresh (`GET v1/me`).
3. Finanzas y Accesos se ocultan si no tienen módulos permitidos; Mi Hogar y Comunidad siempre visibles (tienen módulos públicos).
4. Categorías: Finanzas (Pagos, Mensualidades, Reportes, Mapa Residencial); Mi Hogar (Censo, Cuentas Vinculadas, Mascotas, Identificar Mascota, Vehículos); Comunidad (Eventos, Quejas, Reglamentos, Avisos); Accesos (Tarjetas, Claves, Historial).
5. Si una categoría pasa de 0 a ≥ 1 módulos tras `/v1/me`, su pestaña aparece; si queda en 0 se oculta y, si era la activa, se regresa a Inicio.
6. Si el módulo abierto pierde permiso, se cierra y se vuelve al contenedor.
7. Al abrir un módulo se ocultan la barra superior y la inferior; al volver se restauran y se actualiza el badge de Avisos.
8. Botón atrás: cierra el módulo abierto; en otra pestaña regresa a Inicio.
9. Barra superior: avisos con badge, apertura (si `acceso.open` o `acceso.create`) y cerrar sesión con confirmación "¿Estás seguro que deseas salir de tu cuenta?".

---

## H9 · Siri, Atajos y Quick Actions para abrir la pluma
**Criterios de aceptación**
1. `AppIntent` "Abrir pluma" con `AppShortcutsProvider`; frases como "dame acceso en RESDE" y "abrir pluma en RESDE".
2. Intent por ubicación: "Abrir pluma: {calle y número}", priorizando la ubicación activa; acceso genérico con `ubicacionSeleccionadaId`.
3. Quick Actions del ícono (`UIApplicationShortcutItem`) con la ubicación activa y una por ubicación.
4. Resolución de ubicación: `ubicacion_id` explícito → coincidencia normalizada por calle y número (sin acentos ni `#`) → ubicación activa.
5. Antes de llamar `POST v1/pluma/abrir`: dispositivo desbloqueado (`authenticationPolicy = .requiresAuthentication`), sesión activa, permiso `acceso.open` y conexión a internet.
6. Respuesta hablada: "Pluma abierta" (con la ubicación si hay varias) o el motivo del servidor (por ejemplo `422 PAGO_PENDIENTE`).
7. Los accesos se sincronizan al iniciar sesión, al cambiar de ubicación y tras `/v1/me`; se eliminan al cerrar sesión o al perder `acceso.open`.

**Requiere iPhone físico.**

---

## H10 · Ajustes menores de paridad
**Criterios de aceptación**
1. `POST v1/pluma/abrir` envía `ip_address` (hoy se envía `ip`) junto con `ubicacion_id` y `dispositivo`.
2. Login envía `nivel` como `application/x-www-form-urlencoded` (hoy JSON) y el mensaje de error sale de `msj`/`message` con fallback "Credenciales incorrectas.".
3. Carrusel del Home con las 6 tarjetas, textos y colores de la spec (Cuota, Próximas reservas, Censo, Vehículos, Mascotas, Tarjetas) y las 6 peticiones en paralelo.
4. Grid financiero 2×2 y panorama anual de 12 meses con los colores de estatus.
5. Reservas: mínimo 36 h de anticipación, duración máxima 5 h, diálogo de resumen y colores del calendario (rojo, verde, amarillo).
6. Historial de accesos con `page`, `per_page` y `estado`.
7. Reglamentos abre el PDF con `QLPreviewController`.
8. Logo del residencial: si la cadena Base64 contiene coma, se decodifica la segunda parte.
9. `app_version` y `CFBundleShortVersionString` suben a 1.1.0 (build 8).

---

## Riesgos y dependencias
- **Push real y Siri:** solo se prueban en iPhone físico; requieren capability Push en el App ID y la clave APNs `.p8` en el backend.
- **Backend:** confirmar nombres de campos de `v1/me`, `avisos`, `vehiculos/lista` y los endpoints de pagos antes de decodificar; si cambian, hay que ajustar modelos.
- **H6 es la historia más grande (13 pts):** si hay riesgo, entregar primero la pestaña mensual y dejar anual y evento para el siguiente corte.
- **H8 cambia la navegación completa:** conviene hacerla después de H1–H5 para no rehacer rutas.
