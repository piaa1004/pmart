package com.pmart.delivery.dispatch.application;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.clearInvocations;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import com.pmart.common.messaging.EventEnvelope;
import com.pmart.delivery.dispatch.infrastructure.DispatchStore;
import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.Arrays;
import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.jspecify.annotations.Nullable;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import tools.jackson.databind.ObjectMapper;
import tools.jackson.databind.json.JsonMapper;
import tools.jackson.databind.node.ObjectNode;

/** 회수 요청사항 저장(계약 0.21.0) — 반품·교환 모두 적고, 종류는 claimType 그대로. */
class ClaimReturnHandlerTest {

  static final Instant NOW = Instant.parse("2026-12-12T05:00:00Z");

  final ObjectMapper mapper = JsonMapper.builder().build();
  final DispatchStore store = mock(DispatchStore.class);

  @Test
  void returnKeepsPickupNoteAndStaysReturn() {
    assertThat(saved("RETURN", "  문 앞에 둘게요 ")).containsExactly("RETURN", "문 앞에 둘게요");
  }

  @Test
  void missingClaimTypeIsReturnAndKeepsPickupNote() {
    assertThat(saved(null, "문 앞에 둘게요")).containsExactly("RETURN", "문 앞에 둘게요");
  }

  @Test
  void exchangeKeepsPickupNote() {
    assertThat(saved("EXCHANGE", "문 앞에 둘게요")).containsExactly("EXCHANGE", "문 앞에 둘게요");
  }

  @Test
  void missingOrBlankNoteIsNull() {
    assertThat(saved("RETURN", null)).containsExactly("RETURN", null);
    clearInvocations(store);
    assertThat(saved("RETURN", "  ")).containsExactly("RETURN", null);
  }

  /** 저장에 넘긴 {claimType, pickupNote}. 저장은 "이미 있음"(false)으로 답해 배차 시도·사건은 만들지 않는다. */
  private List<@Nullable String> saved(@Nullable String claimType, @Nullable String note) {
    when(store.openClaimReturn("CLM-1")).thenReturn(Optional.empty());
    when(store.lockByOrder("ORD-1")).thenReturn(List.of());
    ObjectNode p = mapper.createObjectNode();
    p.put("claimId", "CLM-1").put("orderId", "ORD-1").put("mfcId", "MFC-1");
    p.put("pickupRequestId", "CLM-1-P1");
    p.putArray("lines").addObject().put("orderLineId", "L-1").put("qty", 1);
    if (claimType != null) {
      p.put("claimType", claimType);
    }
    if (note != null) {
      p.put("pickupNote", note);
    }
    new ClaimReturnHandler(
            store, mock(DispatchEvents.class), mapper, Clock.fixed(NOW, ZoneOffset.UTC))
        .on(
            new EventEnvelope(
                UUID.randomUUID(),
                "ReturnPickupRequested",
                1,
                "claim-service",
                "Claim",
                "CLM-1",
                1,
                NOW,
                EventEnvelope.DEFAULT_TIMEZONE,
                "trace-1",
                null,
                null,
                null,
                EventEnvelope.EventSource.REAL,
                p));
    ArgumentCaptor<String> type = ArgumentCaptor.captor();
    ArgumentCaptor<String> saved = ArgumentCaptor.captor();
    verify(store)
        .insertClaimReturn(
            any(),
            eq("ORD-1"),
            eq("MFC-1"),
            eq("CLM-1"),
            any(),
            any(),
            any(),
            any(),
            type.capture(),
            saved.capture(),
            eq(NOW));
    return Arrays.asList(type.getValue(), saved.getValue());
  }
}
