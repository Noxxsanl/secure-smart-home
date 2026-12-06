import { createPortalProxy } from "@shh/auth/proxy";
import { ADMIN, CUSTOMER, OPERATOR } from "@/config/portals";

// Cổng UX theo cookie phiên của từng cổng (sh_user / sh_admin / sh_operator): chưa có cookie mà vào
// trang riêng tư thì chuyển về trang đăng nhập của cổng đó; đã có cookie mà vào trang đăng nhập (hoặc
// /register của khách) thì chuyển về trang chủ của cổng. Đây chỉ là cổng UX — backend mới xác thực
// JWT ở mọi request /api/**.
export const proxy = createPortalProxy([
  { portal: CUSTOMER, guestOnlyPaths: ["/register"], publicPaths: ["/forgot-password"] },
  { portal: ADMIN, publicPaths: ["/admin/forgot-password"] },
  { portal: OPERATOR, publicPaths: ["/operator/forgot-password"] },
]);

export const config = {
  // Bỏ qua /api (rewrite sang backend), /_next và file tĩnh (có dấu chấm, VD /img-01.webp).
  matcher: ["/((?!api/|_next/|.*\\..*).*)"],
};
