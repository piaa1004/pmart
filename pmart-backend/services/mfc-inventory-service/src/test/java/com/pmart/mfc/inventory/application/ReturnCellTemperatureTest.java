package com.pmart.mfc.inventory.application;

import static org.assertj.core.api.Assertions.assertThatCode;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

import com.pmart.common.web.PmartException;
import com.pmart.mfc.inventory.infrastructure.CountStore;
import com.pmart.mfc.inventory.infrastructure.LocationProjectionStore;
import com.pmart.mfc.inventory.infrastructure.LocationProjectionStore.LocationRow;
import java.time.Clock;
import java.util.Optional;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

/** 반품 칸 온도대(0.56.0) — 그 온도대 반품 칸이 있는 센터에서만 막는다. */
class ReturnCellTemperatureTest {

  private final LocationProjectionStore store = mock(LocationProjectionStore.class);
  private final Locations locations =
      new Locations(store, mock(CountStore.class), Clock.systemUTC());

  private void cell(String code, String zone, String temperature) {
    when(store.byCode("MFC-1", code))
        .thenReturn(
            Optional.of(
                new LocationRow("LOC-" + code, "MFC-1", code, zone, temperature, "ACTIVE", 1)));
  }

  @BeforeEach
  void cells() {
    cell("RTN-A-01", "RETURN", "AMBIENT");
    cell("RTN-C-01", "RETURN", "CHILLED");
    cell("RCV-A-01", "RECEIVING", "AMBIENT");
    when(store.hasReturnLocation("MFC-1", "CHILLED")).thenReturn(true);
  }

  @Test
  void chilledItemGoesToTheChilledReturnCell() {
    assertThatCode(() -> locations.requireReturnTemperature("MFC-1", "RTN-C-01", "CHILLED"))
        .doesNotThrowAnyException();
    assertThatThrownBy(() -> locations.requireReturnTemperature("MFC-1", "RTN-A-01", "CHILLED"))
        .isInstanceOfSatisfying(
            PmartException.class,
            e ->
                org.assertj.core.api.Assertions.assertThat(e.code())
                    .isEqualTo(Locations.TEMPERATURE_ZONE_MISMATCH));
  }

  @Test
  void passesWhenTheCenterHasNoSuchCellOrTheTypeIsUnknownOrItIsAReceivingCell() {
    assertThatCode(() -> locations.requireReturnTemperature("MFC-1", "RTN-A-01", "FROZEN"))
        .as("냉동 반품 칸이 없는 센터")
        .doesNotThrowAnyException();
    assertThatCode(() -> locations.requireReturnTemperature("MFC-1", "RTN-A-01", null))
        .doesNotThrowAnyException();
    assertThatCode(() -> locations.requireReturnTemperature("MFC-1", "RCV-A-01", "CHILLED"))
        .doesNotThrowAnyException();
  }
}
