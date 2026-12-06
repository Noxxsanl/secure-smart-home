import { redirect } from "next/navigation";
import { CUSTOMER } from "@/config/portals";

// Chưa đăng nhập thì AuthGuard của trang chủ sẽ chuyển tiếp về /login.
export default function Home() {
  redirect(CUSTOMER.homePath);
}
