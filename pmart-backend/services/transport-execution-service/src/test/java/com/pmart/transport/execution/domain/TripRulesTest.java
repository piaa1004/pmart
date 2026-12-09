package com.pmart.transport.execution.domain;

import static org.assertj.core.api.Assertions.assertThat;

import java.time.Instant;
import java.time.LocalDate;
import java.util.List;
import org.junit.jupiter.api.Test;

class TripRulesTest {

  static final Instant T0 = Instant.parse("2026-12-01T15:30:00Z"); // 00:30 KST 출차 계획
  static final Instant FAR = Instant.parse("2030-01-01T00:00:00Z");

  @Test
  void handoverComparison() {
    var same = TripRules.compare(List.of("B1", "B2"), List.of("B2", "B1"));
    assertThat(same.result()).isEqualTo("MATCHED");
    var diff = TripRules.compare(List.of("B1", "B2"), List.of("B2", "BX"));
    assertThat(diff.result()).isEqualTo("MISMATCHED");
    assertThat(diff.missing()).containsExactly("B1");
    assertThat(diff.extra()).containsExactly("BX");
  }

  @Test
  void deadlineIsNextDay0730Seoul() {
    assertThat(TripRules.deadline(LocalDate.of(2026, 12, 1)))
        .isEqualTo(Instant.parse("2026-12-01T22:30:00Z"));
  }

  @Test
  void etaFromActualDepartureAndArrivals() {
    var stops =
        List.of(
            new TripRules.StopIn(1, 200, T0.plusSeconds(200 * 60), null, null),
            new TripRules.StopIn(2, 20, T0.plusSeconds(250 * 60), null, null));
    // 40분 늦게 출차 → 정차 1 예상 = 출차 + 200분(계획 + 40분 → 지연), 정차 2 = + 30 + 20
    Instant late = T0.plusSeconds(40 * 60);
    var e = TripRules.eta(stops, T0, late, late, FAR, false);
    assertThat(e.get(0).estimatedArrival()).isEqualTo(late.plusSeconds(200 * 60));
    assertThat(e.get(0).delayed()).isTrue();
    assertThat(e.get(1).estimatedArrival()).isEqualTo(late.plusSeconds(250 * 60));
    // 제시간 출차면 지연 아님, 07:30 마감을 넘으면 지연
    var ok = TripRules.eta(stops, T0, T0, T0, FAR, false);
    assertThat(ok.get(0).delayed()).isFalse();
    var tight = TripRules.eta(stops, T0, T0, T0, T0.plusSeconds(210 * 60), false);
    assertThat(tight.get(0).delayed()).isFalse();
    assertThat(tight.get(1).delayed()).isTrue();
    // 도착한 정차는 실제 도착 시각
    var arrived =
        List.of(
            new TripRules.StopIn(
                1,
                200,
                T0.plusSeconds(200 * 60),
                T0.plusSeconds(190 * 60),
                T0.plusSeconds(215 * 60)),
            new TripRules.StopIn(2, 20, T0.plusSeconds(250 * 60), null, null));
    var a = TripRules.eta(arrived, T0, T0, T0.plusSeconds(215 * 60), FAR, false);
    assertThat(a.get(0).estimatedArrival()).isEqualTo(T0.plusSeconds(190 * 60));
    assertThat(a.get(1).estimatedArrival()).isEqualTo(T0.plusSeconds(235 * 60));
  }

  @Test
  void beforeDepartureCountsFromLaterOfPlanAndNow() {
    var stops = List.of(new TripRules.StopIn(1, 60, T0.plusSeconds(60 * 60), null, null));
    // 계획 출차 전에 보면 계획 출차부터
    var early = TripRules.eta(stops, T0, null, T0.minusSeconds(3600), FAR, false);
    assertThat(early.get(0).estimatedArrival()).isEqualTo(T0.plusSeconds(60 * 60));
    // 계획 출차가 지났는데 아직 출차 안 했으면 지금부터(늦어진 만큼 지연)
    Instant now = T0.plusSeconds(45 * 60);
    var waiting = TripRules.eta(stops, T0, null, now, FAR, false);
    assertThat(waiting.get(0).estimatedArrival()).isEqualTo(now.plusSeconds(60 * 60));
    assertThat(waiting.get(0).delayed()).isTrue();
  }

  @Test
  void missingArrivalIsNotEstimatedEarlierThanNowUnlessEnded() {
    var stops = List.of(new TripRules.StopIn(1, 30, T0.plusSeconds(30 * 60), null, null));
    Instant now = T0.plusSeconds(90 * 60); // 출차 + 30분 예정이었지만 90분 지나도 도착 기록 없음
    var live = TripRules.eta(stops, T0, T0, now, FAR, false);
    assertThat(live.get(0).estimatedArrival()).isEqualTo(now);
    assertThat(live.get(0).delayed()).isTrue();
    // 끝난 운행은 지금으로 끌어올리지 않는다
    var ended = TripRules.eta(stops, T0, T0, now, FAR, true);
    assertThat(ended.get(0).estimatedArrival()).isEqualTo(T0.plusSeconds(30 * 60));
  }

  @Test
  void unloadingStillRunningPushesNextStopFromNow() {
    // 정차 1 에 도착했지만 아직 출발 기록이 없고 하차 30분이 지났으면 다음 정차는 지금부터
    var stops =
        List.of(
            new TripRules.StopIn(1, 60, T0.plusSeconds(60 * 60), T0.plusSeconds(60 * 60), null),
            new TripRules.StopIn(2, 10, T0.plusSeconds(100 * 60), null, null));
    Instant now = T0.plusSeconds(120 * 60);
    var e = TripRules.eta(stops, T0, T0, now, FAR, false);
    assertThat(e.get(1).estimatedArrival()).isEqualTo(now.plusSeconds(10 * 60));
  }

  @Test
  void duplicateBoxScansCountOnce() {
    var c = TripRules.compare(List.of("B1", "B1", "B2"), List.of("B2", "B1"));
    assertThat(c.result()).isEqualTo("MATCHED");
    assertThat(c.missing()).isEmpty();
  }
}
