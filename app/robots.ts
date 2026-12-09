import type {MetadataRoute} from 'next';
export default function robots():MetadataRoute.Robots{return{rules:{userAgent:'*',allow:'/',disallow:['/workspace','/sign-in','/api/','/kiosk', '/app','/sign-up','/forgot-password','/update-password','/auth/']},sitemap:process.env.NEXT_PUBLIC_SITE_URL?`${process.env.NEXT_PUBLIC_SITE_URL}/sitemap.xml`:undefined}}
