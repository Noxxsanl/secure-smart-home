import { NextResponse, type NextRequest } from "next/server";
import { REAUTH_PARAM, SESSION_COOKIES } from "./model/session";
import type { PortalConfig } from "./model/types";

// ---------------------------------------------------------------------------
// Proxy (Next 16, thay middleware) dùng chung cho các cổng của app web. Đây chỉ là
// cổng UX: nhìn sự có mặt của cookie phiên để chuyển hướng sớm, KHÔNG xác thực.
// Backend kiểm tra JWT ở mọi request `/api/**`; cookie giả hoặc hết hạn vẫn nhận
// 401 và AuthProvider phía client đưa người dùng về trang đăng nhập.
//
// App gọi `createPortalProxy` trong `src/proxy.ts` và tự khai báo `config.matcher`
// (Next yêu cầu matcher là hằng số tĩnh trong file đó).
// ---------------------------------------------------------------------------

export type PortalProxyEntry = {
  portal: PortalConfig;
  /** Trang chỉ dành cho người chưa đăng nhập (ngoài trang login), đường dẫn đầy đủ, VD "/register". */
  guestOnlyPaths?: string[];
  /** Trang ai cũng vào được, proxy không chuyển hướng, đường dẫn đầy đủ, VD "/admin/forgot-password". */
  publicPaths?: string[];
};

/** `base` là tiền tố của `pathname` theo ranh giới segment; base "" khớp mọi thứ. */
function underBase(pathname: string, base: string): boolean {
  return base === "" || pathname === base || pathname.startsWith(`${base}/`);
}

export function createPortalProxy(entries: PortalProxyEntry[]) {
  const portals = entries
    .map(({ portal, guestOnlyPaths = [], publicPaths = [] }) => ({
      portal,
      cookieName: SESSION_COOKIES[portal.role],
      guestOnly: new Set([portal.loginPath, ...guestOnlyPaths]),
      publicPaths: new Set(publicPaths),
    }))
    // Tiền tố dài nhất thắng: "/admin/x" thuộc cổng admin, còn lại rơi về cổng gốc ("").
    .sort((a, b) => b.portal.basePath.length - a.portal.basePath.length);

  function redirectTo(request: NextRequest, pathname: string) {
    const url = request.nextUrl.clone();
    url.pathname = pathname;
    url.search = "";
    return NextResponse.redirect(url);
  }

  return function portalProxy(request: NextRequest): NextResponse {
    const { pathname, searchParams } = request.nextUrl;
    const entry = portals.find((p) => underBase(pathname, p.portal.basePath));
    if (!entry) return NextResponse.next();

    const { portal } = entry;
    const hasSession = Boolean(request.cookies.get(entry.cookieName)?.value);

    if (entry.guestOnly.has(pathname)) {
      // Có `?reauth=` nghĩa là client đã biết phiên hết hiệu lực → để trang login hiện ra.
      if (hasSession && !searchParams.has(REAUTH_PARAM)) return redirectTo(request, portal.homePath);
      return NextResponse.next();
    }

    if (entry.publicPaths.has(pathname)) return NextResponse.next();

    if (!hasSession) return redirectTo(request, portal.loginPath);
    return NextResponse.next();
  };
}
