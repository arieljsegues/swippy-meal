This is a [Next.js](https://nextjs.org) project bootstrapped with [`create-next-app`](https://nextjs.org/docs/app/api-reference/cli/create-next-app).

## Getting Started

First, run the development server:

```bash
npm run dev
# or
yarn dev
# or
pnpm dev
# or
bun dev
```

Open [http://localhost:3000](http://localhost:3000) with your browser to see the result.

You can start editing the page by modifying `app/page.tsx`. The page auto-updates as you edit the file.

This project uses [`next/font`](https://nextjs.org/docs/app/building-your-application/optimizing/fonts) to automatically optimize and load [Geist](https://vercel.com/font), a new font family for Vercel.

## Learn More

To learn more about Next.js, take a look at the following resources:

- [Next.js Documentation](https://nextjs.org/docs) - learn about Next.js features and API.
- [Learn Next.js](https://nextjs.org/learn) - an interactive Next.js tutorial.

You can check out [the Next.js GitHub repository](https://github.com/vercel/next.js) - your feedback and contributions are welcome!

## Deploy on Vercel

The easiest way to deploy your Next.js app is to use the [Vercel Platform](https://vercel.com/new?utm_medium=default-template&filter=next.js&utm_source=create-next-app&utm_campaign=create-next-app-readme) from the creators of Next.js.

Check out our [Next.js deployment documentation](https://nextjs.org/docs/app/building-your-application/deploying) for more details.

## Notificaciones Web Push

1. Aplica la migración `supabase/migrations/20261215120000_web_push.sql` al proyecto que ya contiene el menú y la lista de la compra. Usa el SQL Editor o el flujo de migraciones del proyecto.
   Aplica también `supabase/migrations/20261218120000_morning_menu_preview.sql` para que el aviso diario incluya el menú de hoy y mañana.
2. Genera un par de claves VAPID con `npx --yes web-push@3.6.7 generate-vapid-keys` y un token aleatorio de 32 bytes para el programador. Configura los secretos de la Edge Function `SWIPPY_VAPID_PUBLIC`, `SWIPPY_VAPID_PRIVATE`, `SWIPPY_VAPID_SUBJECT` (por ejemplo, un `mailto:` de contacto) y `SWIPPY_PUSH_WORKER_TOKEN`. Despliega `send-push` con `supabase functions deploy send-push --project-ref <project-ref> --no-verify-jwt`. La función autentica las llamadas con el token del programador. Usa el `project-ref` de la URL de Supabase que utiliza el frontend.
3. En Supabase Vault, crea los secretos `swippy_project_url` (URL de la API de Supabase), `swippy_vapid_public` (la misma clave pública) y `swippy_push_worker_token` (el mismo token del programador). La clave VAPID privada se queda en los secretos de la función.
4. Autoriza las cuentas del hogar desde el SQL Editor. Usa los UUID de **Authentication → Users**.

   ```sql
   insert into swippy_push.members (user_id)
   values ('<UUID de la cuenta>')
   on conflict do nothing;
   ```

5. Publica el frontend en GitHub Pages. En iPhone, abre la app desde la pantalla de inicio. En ambos móviles, inicia sesión y abre la campana para activar los avisos y enviar la prueba. El programador procesa la cola cada minuto.

Para comprobar la entrega, envía una prueba con la pantalla bloqueada, marca **Descongelar** o **Comprar** en un plato del día y, desde una cuenta distinta, añade un producto a **Otros artículos**. Al tocar el aviso de compra debe abrirse la lista. El resumen sale a partir de las 08:00 de Madrid, una vez al día por dispositivo con recordatorio activo. Incluye la comida y cena de hoy y mañana (también si no están planificadas), recuerda revisar la descongelación de hoy, descongelar hoy los platos de mañana marcados y comprar los platos marcados. Para previsualizarlo sin enviar avisos, ejecuta `select swippy_push.morning_summary((now() at time zone 'Europe/Madrid')::date);` desde el SQL Editor.

Si un envío falla, consulta `cron.job_run_details`, los registros de `send-push` y las columnas `attempts`, `last_status` y `finished_at` de `swippy_push.queue`. Mantén las mismas claves VAPID en despliegues posteriores para conservar las suscripciones.
