"use client";

import { useEffect } from "react";

/**
 * Sign-in and sign-out change who the browser is acting as, so they finish with a full page load.
 * A soft navigation would keep the previous person's cached database token and Realtime connection.
 */
export function useHardRedirect(path: string | undefined) {
  useEffect(() => {
    if (path) window.location.assign(path);
  }, [path]);
}
