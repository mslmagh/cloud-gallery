import { InteractionRequiredAuthError, PublicClientApplication } from '@azure/msal-browser';

const tenantId = import.meta.env.VITE_TENANT_ID;
const clientId = import.meta.env.VITE_CLIENT_ID;
const scopes = [`api://${clientId}/access_as_user`];

const msal = new PublicClientApplication({
  auth: {
    clientId,
    // Tenant-specific authority: only accounts of this Entra ID tenant can sign in.
    authority: `https://login.microsoftonline.com/${tenantId}`,
    redirectUri: `${window.location.origin}/`,
  },
  cache: { cacheLocation: 'sessionStorage' },
});

/** Completes a pending sign-in redirect and returns the signed-in account, if any. */
export async function initAuth() {
  await msal.initialize();
  const result = await msal.handleRedirectPromise();
  const account = result?.account ?? msal.getAllAccounts()[0] ?? null;
  if (account) msal.setActiveAccount(account);
  return { account, justSignedIn: Boolean(result) };
}

export const signIn = () => msal.loginRedirect({ scopes });

export const signOut = () => msal.logoutRedirect();

/** Access token for the API; refreshes silently and falls back to a redirect. */
export async function getToken() {
  const account = msal.getActiveAccount();
  try {
    return (await msal.acquireTokenSilent({ scopes, account })).accessToken;
  } catch (error) {
    if (error instanceof InteractionRequiredAuthError) {
      await msal.acquireTokenRedirect({ scopes, account });
    }
    throw error;
  }
}
