const dinero = new Intl.NumberFormat("es-DO", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
export const rd = (n) => (n == null ? "—" : `RD$ ${dinero.format(n)}`);
export const pct = (n) => (n == null ? "—" : `${Number(n).toLocaleString("es-DO", { maximumFractionDigits: 2 })} %`);

const fechaHora = new Intl.DateTimeFormat("es-DO", {
  day: "2-digit", month: "2-digit", year: "numeric", hour: "numeric", minute: "2-digit",
  timeZone: "America/Santo_Domingo",
});
export const fecha = (d) => (d ? fechaHora.format(new Date(d)) : "—");

export const CALIDADES = [
  { valor: "genuina", nombre: "Genuina", sufijo: "-G" },
  { valor: "reemplazo", nombre: "Reemplazo", sufijo: "-R" },
  { valor: "usada", nombre: "Usada", sufijo: "-U" },
];
export const nombreCalidad = (v) => CALIDADES.find((c) => c.valor === v)?.nombre ?? v;
/** Igual que la base: el sufijo -G / -R / -U de la referencia decide la calidad (obligatorio). */
export const calidadPorSufijo = (ref) =>
  CALIDADES.find((c) => (ref ?? "").trim().toUpperCase().endsWith(c.sufijo))?.valor ?? null;
/** Sin guion: termina en G = genuina; todo lo demás = reemplazo (se puede cambiar a mano). */
export const calidadSugerida = (ref) => {
  const r = (ref ?? "").trim().toUpperCase();
  return calidadPorSufijo(r) ?? (r.endsWith("G") ? "genuina" : "reemplazo");
};

export const anios = (desde, hasta) =>
  desde == null ? "Todos" : hasta == null || hasta === desde ? String(desde) : `${desde}–${hasta}`;

export const numeroDoc = (prefijo, n) => (n == null ? "—" : `${prefijo}-${String(n).padStart(5, "0")}`);

export const TIPOS_MOVIMIENTO = {
  inicial: "Carga inicial", entrada: "Entrada", ajuste: "Ajuste", retencion: "Retenida",
  liberacion: "Liberada", salida: "Facturada", devolucion: "Devolución",
};
