import type {MetadataRoute} from 'next';
export default function sitemap():MetadataRoute.Sitemap{const base=process.env.NEXT_PUBLIC_SITE_URL;if(!base)return[];return['','/start-trial','/privacy','/terms'].map(path=>({url:base+path}))}
