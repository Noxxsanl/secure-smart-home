import type { PortalConfig, PortalLoginPaths } from "@shh/auth";

// 3 cổng trong MỘT app Next, tách nhau bằng tiền tố đường dẫn: khách ở gốc, Admin dưới /admin,
// Operator dưới /operator. `homePath` / `loginPath` là đường dẫn ĐẦY ĐỦ (đã gồm tiền tố).
// Qua nginx mỗi cổng một host (localhost, admin.localhost, operator.localhost) nên mọi link trong app
// chỉ dùng đường dẫn tương đối — không hard-code host/cổng. Chuyển cổng luôn là tải lại trang.
export const CUSTOMER: PortalConfig = {
  role: "user",
  name: "Smart Home",
  basePath: "",
  homePath: "/home",
  loginPath: "/login",
};

export const ADMIN: PortalConfig = {
  role: "admin",
  name: "Smart Home Admin",
  basePath: "/admin",
  homePath: "/admin/dashboard",
  loginPath: "/admin/login",
};

export const OPERATOR: PortalConfig = {
  role: "operator",
  name: "Smart Home Operator",
  basePath: "/operator",
  homePath: "/operator/dashboard",
  loginPath: "/operator/login",
};

/**
 * Trang đăng nhập của từng role — nguồn duy nhất, dựng từ `loginPath` ở trên. Layout mỗi cổng truyền vào
 * AuthProvider để dẫn người đăng nhập nhầm cổng sang đúng nơi (tải lại trang bằng thẻ <a>).
 */
export const LOGIN_PATHS: PortalLoginPaths = {
  user: CUSTOMER.loginPath,
  admin: ADMIN.loginPath,
  operator: OPERATOR.loginPath,
};

/** Trang chủ của cổng chứa `pathname` (dùng cho 404 / trang lỗi nằm ngoài layout của từng cổng). */
export function homePathFor(pathname: string | null): string {
  for (const portal of [ADMIN, OPERATOR]) {
    if (pathname === portal.basePath || pathname?.startsWith(`${portal.basePath}/`)) return portal.homePath;
  }
  return CUSTOMER.homePath;
}
