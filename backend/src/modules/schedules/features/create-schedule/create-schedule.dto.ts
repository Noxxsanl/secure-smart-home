// Parse body POST /homes/:homeId/schedules (hợp đồng §2.1). Chỉ kiểm CÚ PHÁP từng trường; quyền, loại thiết bị và
// khoảng thời gian (cần múi giờ nhà) kiểm ở create-schedule.handler.ts.
import { requireEnum, requireId, requireInt } from "../../../../shared/validation/validate";
import { AC_SETPOINT_MAX, AC_SETPOINT_MIN } from "../../../devices";
import { parseWhen } from "../../domain/when";
import { SCHEDULE_ACTIONS, type ScheduleInput } from "../../domain/schedule.types";

export function parseScheduleBody(body: Record<string, unknown>): ScheduleInput {
  const deviceId = requireId(body.device_id, "device_id");
  const action = requireEnum(body.action, "action", SCHEDULE_ACTIONS);
  let temperature: number | null = null;
  if (action === "set_temp") {
    temperature = requireInt(body.temperature, "temperature", { min: AC_SETPOINT_MIN, max: AC_SETPOINT_MAX });
  }
  return { deviceId, action, temperature, when: parseWhen(body.when) };
}
