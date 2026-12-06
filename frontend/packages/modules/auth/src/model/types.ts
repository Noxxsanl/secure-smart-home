export type UserRole = "admin" | "operator" | "user";

// MeUser (CONTRACT §2.1) — backend trả về ở mọi endpoint login / me / register.
export type User = {
  id: number;
  role: UserRole;
  // Staff: tên đăng nhập. Khách hàng: backend trả email vào trường này.
  username: string;
  email: string | null;
  // full_name ?? username
  display_name: string;
  // Chỉ tài khoản khách hàng (role=user) mới gắn với một Customer; staff là null.
  customer_id: number | null;
  // Mã người dùng của khách (VD "dat#4821") — dùng khi nhờ hỗ trợ gán nhà; staff là null.
  user_tag: string | null;
};

// Đăng ký tài khoản khách hàng trên cổng web (CONTRACT §2.3).
export type RegisterInput = {
  full_name: string;
  email: string;
  password: string;
  phone?: string;
};

// App web gộp 3 cổng (admin / operator / user), mỗi cổng phục vụ đúng 1 role hệ thống và
// nằm dưới một tiền tố đường dẫn. Layout của từng cổng truyền cấu hình này vào AuthProvider;
// guard, login và khung giao diện dùng chung đọc lại qua useAuth().portal thay vì hard-code route hay role.
export type PortalConfig = {
  role: UserRole;
  name: string;
  /** Tiền tố đường dẫn của cổng: "" (khách), "/admin", "/operator" — không có "/" ở cuối. */
  basePath: string;
  /** Đường dẫn ĐẦY ĐỦ (đã có tiền tố cổng), VD "/admin/dashboard". */
  homePath: string;
  /** Đường dẫn ĐẦY ĐỦ (đã có tiền tố cổng), VD "/admin/login". */
  loginPath: string;
};

// Trang đăng nhập của từng cổng (đường dẫn đầy đủ) — chỉ người đăng nhập nhầm cổng sang đúng nơi.
// Nguồn duy nhất là app (apps/web/src/config/portals.ts, dựng từ loginPath của từng cổng); app truyền vào
// <AuthProvider loginPaths={…}> và đọc lại qua useAuth().loginPaths.
// Chuyển cổng luôn là tải lại trang (thẻ <a>), vì mỗi cổng có phiên và cache riêng.
export type PortalLoginPaths = Record<UserRole, string>;

export const ROLE_LABELS: Record<UserRole, string> = {
  admin: "Quản trị viên",
  operator: "Vận hành",
  user: "Khách hàng",
};

export const PORTAL_LABELS: Record<UserRole, string> = {
  admin: "cổng Quản trị (Admin)",
  operator: "cổng Vận hành (Operator)",
  user: "cổng Khách hàng",
};
