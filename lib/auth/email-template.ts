/**
 * The look of the verification and password-reset emails.
 *
 * Built for mail apps rather than browsers: tables for layout, inline styles, solid colors, system
 * fonts for body text. The heading asks for Oswald and falls back to Arial Narrow where a mail app
 * will not load web fonts. Mail apps that honor `prefers-color-scheme` get the dark palette; the
 * rest show the light one. This file has no imports so it can be rendered and tested on its own.
 */

export type AuthEmailKind = "verify" | "reset";

export type AuthEmailInput = {
  kind: AuthEmailKind;
  /** The person's name, or null. Only the first word is used. */
  name: string | null;
  /** The one-time link, already built from the site URL. */
  url: string;
  /** Absolute URL of the school seal. */
  logoUrl: string;
  /** The address the email is sent from, shown so people can tell real mail from fake. Empty hides the notice. */
  sender: string;
  /** Where to report a message from any other address, such as an email address or an office. Optional. */
  reportContact?: string;
};

const COPY = {
  verify: {
    subject: "Verify your email address",
    preheader: "Confirm this address to finish creating your account.",
    eyebrow: "Verify email",
    heading: "One last step",
    paragraphs: [
      "Confirm this address to finish creating your ASK Student Gov account.",
      "When you open the link you will be asked for the password you chose. That stops anyone else from verifying an account in your name.",
    ],
    button: "Verify email",
    expiry: "The link works for 24 hours.",
    note: "Did not sign up? Ignore this email. Nothing happens until the link is opened and the password is entered.",
  },
  reset: {
    subject: "Set a new password",
    preheader: "Use this link to choose a new password. It works once, for one hour.",
    eyebrow: "Password reset",
    heading: "Set a new password",
    paragraphs: [
      "Use the button below to choose a new password for your ASK Student Gov account.",
      "Setting a new password signs you out on every device.",
    ],
    button: "Set new password",
    expiry: "The link works once and expires in one hour.",
    note: "Did not ask for this? Ignore this email. Your password stays the same.",
  },
} as const;

const escapeHtml = (value: string) =>
  value.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c] as string);

const SANS = "-apple-system,'Segoe UI',Roboto,Helvetica,Arial,sans-serif";
const DISPLAY = "Oswald,'Arial Narrow','Helvetica Neue',Arial,sans-serif";
const MONO = "ui-monospace,'SF Mono',Menlo,Consolas,monospace";

function greetingFor(name: string | null) {
  const first = name?.trim().split(/\s+/)[0];
  return first ? `Hi ${first},` : "Hi,";
}

function senderNotice(sender: string, reportContact?: string) {
  const report = reportContact?.trim() ? `Report it right away to ${reportContact.trim()}.` : "Report it right away.";
  return `We only email from ${sender}. If a message that says it is from ASK Student Gov comes from any other address, do not open its links. ${report}`;
}

export function renderAuthEmail(input: AuthEmailInput): { subject: string; html: string; text: string } {
  const copy = COPY[input.kind];
  const sender = input.sender.trim();
  const domain = sender.split("@")[1] ?? "";
  const greeting = greetingFor(input.name);
  const url = escapeHtml(input.url);
  const notice = sender ? senderNotice(sender, input.reportContact) : "";
  const authorised = sender
    ? `ASK Student Gov sends email from ${sender}. ${domain} has authorised the American School of Kosova to use this address for this system.`
    : "";

  const paragraphs = copy.paragraphs
    .map((p) => `<p class="ink" style="margin:0 0 14px;font-size:16px;line-height:25px;color:#0D1330;">${escapeHtml(p)}</p>`)
    .join("");

  const noticeBox = notice
    ? `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin:8px 0 14px;"><tr><td class="line" style="border:1px solid #DDE1F0;border-radius:8px;padding:14px 16px;">
<p class="ink" style="margin:0 0 6px;font-size:14px;line-height:20px;font-weight:600;color:#0D1330;">Check the sender</p>
<p class="muted" style="margin:0;font-size:14px;line-height:21px;color:#566086;">${escapeHtml(notice)}</p>
</td></tr></table>`
    : "";

  const html = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark">
<meta name="supported-color-schemes" content="light dark">
<title>${escapeHtml(copy.subject)}</title>
<style>
body,table,td,a{-webkit-text-size-adjust:100%;-ms-text-size-adjust:100%;}
table,td{mso-table-lspace:0pt;mso-table-rspace:0pt;}
img{border:0;outline:none;text-decoration:none;}
@media (max-width:480px){
.outer{padding:16px !important;}
.container{width:100% !important;}
.px{padding-left:22px !important;padding-right:22px !important;}
.h1{font-size:30px !important;}
.btn-table{width:100% !important;}
.btn-a{display:block !important;}
}
@media (prefers-color-scheme:dark){
.bg-page{background-color:#070A1A !important;}
.bg-card{background-color:#12162E !important;}
.bg-code{background-color:#0C1028 !important;}
.bg-footer{background-color:#0F1329 !important;}
.ink{color:#E8EAF7 !important;}
.muted{color:#A3ACD3 !important;}
.eyebrow{color:#FF8A85 !important;}
.line{border-color:#252B4D !important;}
.btn-td{background-color:#8C9BFF !important;}
.btn-a{color:#0B0E1F !important;}
}
</style>
</head>
<body class="bg-page" style="margin:0;padding:0;background-color:#EEF0F8;">
<div style="display:none;max-height:0;overflow:hidden;opacity:0;mso-hide:all;color:transparent;">${escapeHtml(copy.preheader)}${"&nbsp;&zwnj;".repeat(40)}</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" class="bg-page" style="background-color:#EEF0F8;">
<tr><td align="center" class="outer" style="padding:32px 16px;">
<table role="presentation" width="600" cellpadding="0" cellspacing="0" border="0" class="container bg-card line" style="width:600px;max-width:600px;background-color:#FFFFFF;border:1px solid #DDE1F0;border-radius:12px;border-collapse:separate;overflow:hidden;">
<tr><td style="font-size:0;line-height:0;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>
<td width="34%" height="6" bgcolor="#EB3438" style="height:6px;font-size:0;line-height:0;background-color:#EB3438;">&nbsp;</td>
<td width="33%" height="6" bgcolor="#FFFFFF" style="height:6px;font-size:0;line-height:0;background-color:#FFFFFF;">&nbsp;</td>
<td width="33%" height="6" bgcolor="#0003DC" style="height:6px;font-size:0;line-height:0;background-color:#0003DC;">&nbsp;</td>
</tr></table>
</td></tr>
<tr><td class="px" bgcolor="#0B1250" style="background-color:#0B1250;padding:18px 36px;">
<table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr>
<td style="padding-right:12px;vertical-align:middle;"><img src="${escapeHtml(input.logoUrl)}" width="44" height="44" alt="" style="display:block;width:44px;height:44px;border-radius:50%;background-color:#FFFFFF;"></td>
<td style="vertical-align:middle;font-family:${DISPLAY};font-weight:600;font-size:22px;line-height:22px;letter-spacing:1.3px;text-transform:uppercase;color:#FFFFFF;">ASK Student Gov</td>
</tr></table>
</td></tr>
<tr><td class="px" style="padding:36px 36px 22px;font-family:${SANS};">
<p class="eyebrow" style="margin:0 0 10px;font-size:12px;line-height:12px;font-weight:600;letter-spacing:2px;text-transform:uppercase;color:#C7242A;">${escapeHtml(copy.eyebrow)}</p>
<h1 class="h1 ink" style="margin:0 0 20px;font-family:${DISPLAY};font-weight:600;font-size:36px;line-height:40px;letter-spacing:0.4px;text-transform:uppercase;color:#0D1330;">${escapeHtml(copy.heading)}</h1>
<p class="ink" style="margin:0 0 14px;font-size:16px;line-height:25px;color:#0D1330;">${escapeHtml(greeting)}</p>
${paragraphs}
<table role="presentation" class="btn-table" cellpadding="0" cellspacing="0" border="0" style="margin:26px 0 12px;"><tr>
<td class="btn-td" align="center" bgcolor="#0003DC" style="background-color:#0003DC;border-radius:8px;">
<a class="btn-a" href="${url}" target="_blank" style="display:inline-block;padding:0 30px;height:50px;line-height:50px;font-family:${SANS};font-size:16px;font-weight:600;color:#FFFFFF;text-decoration:none;text-align:center;">${escapeHtml(copy.button)}</a>
</td></tr></table>
<p class="muted" style="margin:0 0 28px;font-size:13px;line-height:18px;color:#566086;">${escapeHtml(copy.expiry)}</p>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin:0 0 26px;"><tr>
<td class="bg-code line" bgcolor="#F1F3FB" style="background-color:#F1F3FB;border:1px solid #DDE1F0;border-radius:8px;padding:14px 16px;">
<p class="muted" style="margin:0 0 6px;font-size:13px;line-height:18px;color:#566086;">Button not working? Paste this link into your browser:</p>
<p class="ink" style="margin:0;font-family:${MONO};font-size:12.5px;line-height:19px;color:#0D1330;word-break:break-all;">${url}</p>
</td></tr></table>
<p class="muted" style="margin:0 0 14px;font-size:14px;line-height:21px;color:#566086;">${escapeHtml(copy.note)}</p>
${noticeBox}
</td></tr>
<tr><td class="bg-footer line px" bgcolor="#F7F8FC" style="background-color:#F7F8FC;border-top:1px solid #DDE1F0;padding:20px 36px 24px;font-family:${SANS};">
<p class="ink" style="margin:0 0 4px;font-size:13px;line-height:18px;font-weight:600;color:#0D1330;">American School of Kosova</p>
${authorised ? `<p class="muted" style="margin:0 0 8px;font-size:12.5px;line-height:19px;color:#566086;">${escapeHtml(authorised)}</p>` : ""}
<p class="muted" style="margin:0;font-size:12.5px;line-height:19px;color:#566086;">You received this email because this address was used on ASK Student Gov.</p>
</td></tr>
</table>
</td></tr>
</table>
</body>
</html>`;

  const text = [
    "ASK STUDENT GOV",
    "",
    copy.eyebrow.toUpperCase(),
    copy.heading,
    "",
    greeting,
    "",
    ...copy.paragraphs.flatMap((p) => [p, ""]),
    `${copy.button}:`,
    input.url,
    "",
    copy.expiry,
    "",
    copy.note,
    ...(notice ? ["", "CHECK THE SENDER", notice] : []),
    "",
    "--",
    "American School of Kosova",
    ...(authorised ? [authorised] : []),
    "You received this email because this address was used on ASK Student Gov.",
  ].join("\n");

  return { subject: copy.subject, html, text };
}
