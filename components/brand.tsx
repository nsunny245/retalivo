import Link from 'next/link';
export function Brand({dark=false}:{dark?:boolean}){return <Link href="/" className="brand" aria-label="Retalivo home"><img src={dark?'/brand/logo-white.png':'/brand/logo.png'} alt="Retalivo" width="174" height="58"/></Link>}
