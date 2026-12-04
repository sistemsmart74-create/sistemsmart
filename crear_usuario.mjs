import { createClient } from '@supabase/supabase-js';

const supabaseUrl = 'https://nkfflpbozdtgyhdyeaxt.supabase.co';
const serviceRoleKey = 'sb_secret_bgX43g8_kURXpvXykxC1_g_EfZTSnWI';

const supabase = createClient(supabaseUrl, serviceRoleKey, {
  auth: {
    autoRefreshToken: false,
    persistSession: false,
  },
});

async function crearUsuario() {
  try {
    // Obtener el usuario de Supabase
    const { data: { users } } = await supabase.auth.admin.listUsers();
    const user = users.find(u => u.email === 'yonathan@demo.local');

    if (!user) {
      console.error('Usuario yonathan@demo.local no encontrado en auth');
      return;
    }

    console.log('ID de usuario:', user.id);

    // Actualizar la tabla usuarios para vincular el usuario correcto
    const { error: updateError } = await supabase
      .from('usuarios')
      .update({ user_id: user.id })
      .eq('usuario', 'admin');

    if (updateError) {
      console.error('Error vinculando usuario:', updateError);
      return;
    }

    // Actualizar contraseña
    const { error: passError } = await supabase.auth.admin.updateUserById(user.id, {
      password: 'admin123',
    });

    if (passError) {
      console.error('Error actualizando contraseña:', passError);
      return;
    }

    console.log('✅ Usuario "admin" vinculado y contraseña establecida');
  } catch (e) {
    console.error('Error:', e.message);
  }
}

crearUsuario();
