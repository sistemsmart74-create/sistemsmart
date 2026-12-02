// Íconos de línea propios (sin emojis). Para uno nuevo, agregar su trazo aquí.
const TRAZOS = {
  buscar: <><circle cx="11" cy="11" r="7" /><path d="m20 20-3.5-3.5" /></>,
  caja: <><path d="M21 8 12 3 3 8v8l9 5 9-5z" /><path d="m3 8 9 5 9-5M12 13v8" /></>,
  mas: <path d="M12 5v14M5 12h14" />,
  lapiz: <><path d="M4 20h4L19 9l-4-4L4 16z" /><path d="m13.5 6.5 4 4" /></>,
  volver: <path d="M15 18l-6-6 6-6" />,
  cerrar: <path d="M6 6l12 12M18 6 6 18" />,
  salir: <><path d="M15 4h4v16h-4" /><path d="M10 8l-4 4 4 4M6 12h10" /></>,
  ubicacion: <><path d="M12 21s7-6.2 7-12a7 7 0 1 0-14 0c0 5.8 7 12 7 12z" /><circle cx="12" cy="9" r="2.5" /></>,
  etiqueta: <><path d="M3 12V4h8l10 10-8 8z" /><circle cx="7.5" cy="8" r="1.5" /></>,
  foto: <><rect x="3" y="6" width="18" height="14" rx="2" /><circle cx="12" cy="13" r="3.5" /><path d="M8 6l1.5-2h5L16 6" /></>,
  lista: <path d="M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01" />,
  usuario: <><circle cx="12" cy="8" r="4" /><path d="M4 21c1.5-4 4.5-6 8-6s6.5 2 8 6" /></>,
  candado: <><rect x="4" y="11" width="16" height="10" rx="2" /><path d="M8 11V7a4 4 0 0 1 8 0v4" /></>,
  catalogo: <><path d="M4 5h6v6H4zM14 5h6v6h-6zM4 15h6v6H4zM14 15h6v6h-6z" /></>,
  reloj: <><circle cx="12" cy="12" r="9" /><path d="M12 7v5l3 2" /></>,
  descargar: <><path d="M12 4v11M7 10l5 5 5-5" /><path d="M5 20h14" /></>,
  subir: <><path d="M12 15V4M7 9l5-5 5 5" /><path d="M5 20h14" /></>,
  empresa: <><path d="M4 21V5l8-2v18M12 9h8v12" /><path d="M8 8h.01M8 12h.01M8 16h.01M16 13h.01M16 17h.01" /></>,
  enviar: <><path d="M21 3 3 10.5l7 2.5 2.5 7z" /><path d="m21 3-11 10" /></>,
  imprimir: <><path d="M7 9V3h10v6" /><rect x="3" y="9" width="18" height="8" rx="2" /><path d="M7 14h10v7H7z" /></>,
  aviso: <><path d="M12 3 2 20h20z" /><path d="M12 10v4M12 17h.01" /></>,
};

export default function Icono({ nombre, className = "size-4", ...resto }) {
  return (
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round"
         strokeLinejoin="round" className={className} aria-hidden="true" {...resto}>
      {TRAZOS[nombre]}
    </svg>
  );
}
