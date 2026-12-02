// Marcas, modelos y usuarios: listas pequeñas que se cargan una vez y se refrescan al cambiar.
import { useEffect, useState } from "react";
import { db, q } from "./conexion";

let cache = null;
const oyentes = new Set();

async function cargar() {
  const [marcas, modelos, usuarios] = await Promise.all([
    q(db.from("marcas").select("id, nombre, codigo").order("nombre")),
    q(db.from("modelos").select("id, marca_id, nombre, incluye").order("nombre")),
    q(db.from("usuarios").select("user_id, nombre")),
  ]);
  return {
    marcas,
    modelos,
    marca: (id) => marcas.find((m) => m.id === id),
    modelo: (id) => modelos.find((m) => m.id === id),
    usuario: (id) => usuarios.find((u) => u.user_id === id)?.nombre ?? "—",
  };
}

export function refrescarCatalogo() {
  cache = cargar();
  oyentes.forEach((fn) => fn());
}

export function useCatalogo() {
  const [datos, setDatos] = useState(null);
  useEffect(() => {
    let vivo = true;
    const leer = () => { (cache ??= cargar()).then((d) => vivo && setDatos(d)); };
    leer();
    oyentes.add(leer);
    return () => { vivo = false; oyentes.delete(leer); };
  }, []);
  return datos;
}
