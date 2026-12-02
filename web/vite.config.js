import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

// envDir "..": lee el .env de la raíz. Sin VITE_SUPABASE_URL la web corre en MODO DEMO:
// la base de datos (las mismas migraciones) corre dentro del navegador con PGlite.
export default defineConfig({
  plugins: [react(), tailwindcss()],
  envDir: "..",
  optimizeDeps: { exclude: ["@electric-sql/pglite"], esbuildOptions: { target: "es2022" } },
  build: { target: "es2022" },   // conexion.js usa await en el nivel superior
  server: { fs: { allow: [".."] } },
});
