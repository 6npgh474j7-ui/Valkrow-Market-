# Valkrow Market

A mobile-friendly Ghanaian business marketplace.

## Current build
- Supabase email/password authentication (passwords are not stored in application tables)
- Customer and business-owner account types
- Public marketplace with category filters and search
- Business listing creation, WhatsApp contact and optional image upload
- Saved businesses and a basic account dashboard
- Row Level Security for profiles, listings, saved listings and listing images

## Supabase setup (required once)
1. Open the Supabase project connected to this site.
2. Go to **SQL Editor** → **New query**.
3. Open `supabase/schema.sql` in this repository, copy its contents into the SQL editor and run it.
4. In **Authentication → URL Configuration**, set the Site URL to the deployed Netlify URL. Add the Netlify URL to Redirect URLs if prompted.
5. Confirm the project's Data API is enabled.

The frontend uses the Supabase project URL and publishable key. A publishable key is intended for browser use; database access is protected by the RLS policies in the SQL file. Never put a service-role key in this repository.

## Deploy
Netlify can deploy this repository from the `main` branch. The site is a static `index.html` project; no build command is needed.

## Important
The marketplace starts empty rather than showing invented sample sellers or contact numbers. Only real businesses should be listed by their owners. This is an early MVP; payment subscriptions and admin moderation are not included yet.
