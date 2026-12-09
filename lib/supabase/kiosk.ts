import {createClient} from '@supabase/supabase-js';
import {supabaseConfig} from './config';
// Always anonymous: kiosk cookies never grant a tenant dashboard session.
export function kioskClient(){const config=supabaseConfig();return config?createClient(config.url,config.key,{auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}}):null;}
