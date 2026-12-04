# SMTP for the pilot without custom DNS

Recommended temporary option: send through the existing Gmail mailbox using Gmail SMTP. No custom domain is needed because Gmail owns and authenticates gmail.com. This is suitable for a small pilot, subject to Gmail anti-abuse controls and account quotas; use a verified transactional sending domain before a wider launch.

In Supabase → Authentication → Email → SMTP settings:

| Setting | Value |
| --- | --- |
| Sender email | maxdigital245@gmail.com |
| Sender name | Retalivo |
| Host | smtp.gmail.com |
| Port | 465 (SSL), or 587 (STARTTLS) |
| Username | maxdigital245@gmail.com |
| Password | Google App Password for this mailbox; never the normal account password |

The mailbox owner must enable Google 2-Step Verification and create an App Password if eligible. Enter the secret directly in Supabase, never in chat, source code, or public environment variables. Some managed/Advanced Protection/security-key-only accounts do not offer App Passwords. Save SMTP, then test verification and recovery for an external tester. SMTP transport does not automatically add an invitation notification to Retalivo; invitations currently use manual sharing.

Alternative: SendGrid Single Sender Verification verifies an individual inbox without custom DNS and is intended for testing. Account eligibility and approval still apply; domain authentication is recommended before production. Gmail sender deliverability through a third-party provider may be weaker than direct Gmail SMTP.

Supabase's built-in sender restricts delivery to project-team addresses. Resend's resend.dev sandbox only delivers to the Resend account's own address. Neither solves arbitrary external testing without additional setup.

Sources checked 2026-12-05:
- https://developers.google.com/workspace/gmail/imap/imap-smtp
- https://support.google.com/accounts/answer/185833
- https://www.twilio.com/docs/sendgrid/ui/sending-email/sender-verification
- https://www.twilio.com/docs/sendgrid/for-developers/sending-email/sender-identity
- https://supabase.com/docs/guides/auth/auth-smtp
- https://resend.com/docs/knowledge-base/403-error-resend-dev-domain

No provider credential has been created or SMTP setting changed by this implementation.
