// e-CF · cliente de los servicios web de la DGII: autenticación (semilla firmada → token), recepción de e-CF,
// resumen de consumo (RFCE), consulta de estado (trackId), anulación de rangos y aprobación comercial.
import { type Ambiente, estadoDesdeDgii, urlsDgii } from "./formato.ts";

type Firmar = (xml: string) => string;

export class ClienteDgii {
  private token: string | null = null;
  private tokenFc: string | null = null;
  private vence = 0;
  readonly urls: ReturnType<typeof urlsDgii>;
  readonly ambiente: Ambiente;
  private firmar: Firmar;
  private f: typeof fetch;
  constructor(ambiente: Ambiente, firmar: Firmar, f: typeof fetch = fetch) {
    this.ambiente = ambiente; this.firmar = firmar; this.f = f;
    this.urls = urlsDgii(ambiente);
  }

  private async pedir(url: string, init: RequestInit = {}) {
    const r = await this.f(url, init);
    const cuerpo = await r.text();
    let json: unknown = null;
    try { json = JSON.parse(cuerpo); } catch { /* respuesta en texto o XML */ }
    if (!r.ok) {
      const msg = (json as { mensaje?: string; message?: string } | null)?.mensaje ?? (json as { message?: string } | null)?.message ?? cuerpo.slice(0, 300);
      throw new Error(`DGII ${r.status}: ${msg}`);
    }
    return { cuerpo, json };
  }

  /** Semilla → se firma con el certificado de la empresa → token (vale cerca de una hora). */
  async autenticar(base = this.urls.semilla, validar = this.urls.validarSemilla): Promise<string> {
    const { cuerpo: semilla } = await this.pedir(base, { method: "GET" });
    const firmada = this.firmar(semilla);
    const form = new FormData();
    form.append("xml", new Blob([firmada], { type: "text/xml" }), "semilla.xml");
    const { json } = await this.pedir(validar, { method: "POST", body: form });
    const token = (json as { token?: string } | null)?.token;
    if (!token) throw new Error("La DGII no devolvió el token de autenticación");
    return token;
  }

  private async cabeceras(fc = false) {
    if (fc) {
      this.tokenFc ??= await this.autenticar(`${this.urls.autenticacionFc}/Semilla`, `${this.urls.autenticacionFc}/ValidarSemilla`);
      return { Authorization: `Bearer ${this.tokenFc}` };
    }
    if (!this.token || Date.now() > this.vence) {
      this.token = await this.autenticar();
      this.vence = Date.now() + 50 * 60 * 1000;
    }
    return { Authorization: `Bearer ${this.token}` };
  }

  private async subir(url: string, xml: string, nombre: string, fc = false) {
    const form = new FormData();
    form.append("xml", new Blob([xml], { type: "text/xml" }), nombre);
    return this.pedir(url, { method: "POST", body: form, headers: await this.cabeceras(fc) });
  }

  /** e-CF completo → trackId (el resultado se consulta después). */
  async enviarEcf(xmlFirmado: string, nombre: string) {
    const { json } = await this.subir(this.urls.recepcion, xmlFirmado, nombre);
    const trackId = (json as { trackId?: string } | null)?.trackId;
    if (!trackId) throw new Error("La DGII no devolvió el trackId");
    return { trackId, respuesta: json };
  }

  /** Resumen de consumo < 250,000: la respuesta trae el estado de una vez. */
  async enviarRfce(xmlFirmado: string, nombre: string) {
    const { json } = await this.subir(this.urls.recepcionRfce, xmlFirmado, nombre, true);
    const j = json as { estado?: string; mensajes?: unknown[]; codigo?: number } | null;
    return { estado: estadoDesdeDgii(j?.estado), respuesta: json, mensajes: j?.mensajes ?? [] };
  }

  async consultarEstado(trackId: string) {
    const { json } = await this.pedir(`${this.urls.estado}?trackid=${encodeURIComponent(trackId)}`, { headers: await this.cabeceras() });
    const j = json as { estado?: string; mensajes?: unknown[] } | null;
    return { estado: estadoDesdeDgii(j?.estado), respuesta: json, mensajes: j?.mensajes ?? [] };
  }

  async anularRango(xmlFirmado: string, nombre: string) {
    const { json } = await this.subir(this.urls.anulacion, xmlFirmado, nombre);
    return json as { estado?: string; mensajes?: unknown[] } | null;
  }

  async aprobacionComercial(xmlFirmado: string, nombre: string) {
    const { json } = await this.subir(this.urls.aprobacionComercial, xmlFirmado, nombre);
    return json as { estado?: string; mensajes?: unknown[] } | null;
  }
}
