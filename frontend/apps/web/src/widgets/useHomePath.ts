import { useSyncExternalStore } from "react";
import { homePathFor } from "@/config/portals";

const subscribe = () => () => {};

// Trang chủ của cổng theo URL đang xem, cho 404 / trang lỗi nằm ngoài layout của từng cổng. Dùng
// useSyncExternalStore (snapshot server = trang chủ khách) để HTML dựng sẵn của 404 tĩnh không lệch
// với trình duyệt khi hydrate: lần render đầu khớp server, sau đó chuyển sang giá trị thật của URL.
export function useHomePath(): string {
  return useSyncExternalStore(
    subscribe,
    () => homePathFor(window.location.pathname),
    () => homePathFor(null),
  );
}
