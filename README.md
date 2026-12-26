# Colombia Tires

Página web de Colombia Tires, tienda de llantas usadas en New Jersey. Español / inglés, pensada primero para celular. El cliente compra por medida, con un precio por medida.

**Estado:** la tienda y el panel están listos y conectados a la base de datos. Enlace de prueba: https://colombia-tires.netlify.app (con una marca para que los buscadores no la muestren; se quita en `index.html` al abrir al público).

- `index.html`: la tienda.
- `panel.html`: panel privado para pedidos, cantidades y precios. Pide correo y contraseña.
- `privacidad.html`: política de privacidad, en español e inglés.
- `tienda.js`: datos de la tienda (ciudad, WhatsApp, correo, garantía) y conexión. Lo que esté vacío sale en la página con línea punteada. Con `MUESTRA=true` la tienda usa medidas de ejemplo.
- `supabase/migrations/`: tablas y permisos de la base de datos.
- `img/portada.webp`: modelo 3D, no es una foto del inventario.

La clave que aparece en `tienda.js` es pública por diseño: solo deja ver medidas disponibles y crear pedidos pendientes. Las contraseñas y claves secretas nunca van en este repositorio.

Al sitio solo se suben `index.html`, `panel.html`, `privacidad.html`, `tienda.js`, `_headers` e `img/`. Subir cambios a GitHub no actualiza el sitio por sí solo.
