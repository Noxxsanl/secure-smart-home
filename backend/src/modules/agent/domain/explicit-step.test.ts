// Khoá luật "lệnh rõ" (bất biến 8) cho 3 loại tải: đèn, quạt, điều hoà. Hàm thuần, không cần DB.
import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { isExplicitStep } from "./explicit-step";
import type { ExplicitStepDevice, ExplicitStepInput, ExplicitStepWhen } from "./explicit-step";

const NOW: ExplicitStepWhen = { kind: "now" };

const LAMP: ExplicitStepDevice = { id: 1, appliance: "lamp", name: "Đèn phòng khách", roomName: "Phòng khách" };
const FAN: ExplicitStepDevice = { id: 2, appliance: "fan", name: "Quạt phòng khách", roomName: "Phòng khách" };
const AC: ExplicitStepDevice = { id: 3, appliance: "ac", name: "Điều hòa phòng khách", roomName: "Phòng khách" };

function lampStep(utterance: string, evidenceSpan: string, action: "turn_on" | "turn_off", when = NOW): ExplicitStepInput {
  return { evidenceSpan, utterance, device: LAMP, action, temperature: null, when, sameApplianceDevices: [LAMP] };
}

describe("isExplicitStep — đèn/quạt/điều hoà", () => {
  it("'bật đèn' (một đèn) là lệnh rõ", () => {
    assert.equal(isExplicitStep(lampStep("bật đèn", "bật đèn", "turn_on")), true);
  });

  it("'tắt quạt' (một quạt) là lệnh rõ", () => {
    const input: ExplicitStepInput = {
      evidenceSpan: "tắt quạt",
      utterance: "tắt quạt",
      device: FAN,
      action: "turn_off",
      temperature: null,
      when: NOW,
      sameApplianceDevices: [FAN],
    };
    assert.equal(isExplicitStep(input), true);
  });

  it("phủ định ('đừng tắt quạt', 'không bật đèn', 'đừng mở đèn') → không rõ", () => {
    const input: ExplicitStepInput = {
      evidenceSpan: "tắt quạt",
      utterance: "đừng tắt quạt",
      device: FAN,
      action: "turn_off",
      temperature: null,
      when: NOW,
      sameApplianceDevices: [FAN],
    };
    assert.equal(isExplicitStep(input), false);
    assert.equal(isExplicitStep(lampStep("không bật đèn", "bật đèn", "turn_on")), false);
    assert.equal(isExplicitStep(lampStep("đừng mở đèn", "mở đèn", "turn_on")), false);
  });

  it("'tắt đèn đóng cửa': bước tắt đèn vẫn rõ (động từ 'đóng' chỉ là mốc tách câu)", () => {
    assert.equal(isExplicitStep(lampStep("tắt đèn đóng cửa", "tắt đèn", "turn_off")), true);
  });

  it("'đóng đèn' không phải động từ bật/tắt → không rõ", () => {
    assert.equal(isExplicitStep(lampStep("đóng đèn", "đóng đèn", "turn_off")), false);
  });

  it("hướng lệnh ngược với evidence → không rõ", () => {
    assert.equal(isExplicitStep(lampStep("bật đèn", "bật đèn", "turn_off")), false);
  });

  it("evidence nhắc loại tải khác → không rõ", () => {
    assert.equal(isExplicitStep(lampStep("tắt quạt", "tắt quạt", "turn_off")), false);
  });

  it("evidence không nhắc loại tải nào ('đóng cửa', 'mở cửa') → không rõ", () => {
    assert.equal(isExplicitStep(lampStep("đóng cửa", "đóng cửa", "turn_off")), false);
    assert.equal(isExplicitStep(lampStep("mở cửa", "mở cửa", "turn_on")), false);
  });

  it("điều hoà đặt nhiệt độ có con số nói rõ là lệnh rõ", () => {
    const input: ExplicitStepInput = {
      evidenceSpan: "điều hòa 26 độ",
      utterance: "đặt điều hòa 26 độ",
      device: AC,
      action: "set_temp",
      temperature: 26,
      when: NOW,
      sameApplianceDevices: [AC],
    };
    assert.equal(isExplicitStep(input), true);
  });

  it("hai đèn mà câu không chỉ rõ đèn nào → không rõ", () => {
    const other: ExplicitStepDevice = { id: 4, appliance: "lamp", name: "Đèn phòng ngủ", roomName: "Phòng ngủ" };
    const input: ExplicitStepInput = { ...lampStep("bật đèn", "bật đèn", "turn_on"), sameApplianceDevices: [LAMP, other] };
    assert.equal(isExplicitStep(input), false);
  });
});
