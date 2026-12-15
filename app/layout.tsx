import type { Metadata } from 'next';
import './globals.css';
import {connection} from 'next/server';
export const metadata: Metadata = {metadataBase:new URL(process.env.NEXT_PUBLIC_SITE_URL || 'http://localhost:3000'),title:{default:'Retalivo — Your entire shop. In your control.',template:'%s | Retalivo'},description:'Sales, stock, staff and branches in one retail workspace. Built for independent shops and growing retail teams in Pakistan.',robots:{index:process.env.NODE_ENV==='production' && process.env.NEXT_PUBLIC_ALLOW_INDEXING==='true',follow:true}};
export default async function RootLayout({children}:{children:React.ReactNode}){await connection();return <html lang="en" data-scroll-behavior="smooth"><body><a className="skip" href="#main">Skip to content</a>{children}</body></html>}
