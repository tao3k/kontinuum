// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural Context for 15-Slice Total Physical-World
// Decoupling (HostCryptoCap, HostEnsembleCap, Full HostConsoleCap, Binary Storage).

package KontinuumTotalCryptoEnsembleStdioDecoupling {
  private import ScalarValues::*;

  part def CapabilitySlicePort {
    attribute sliceName : String;
    attribute sliceOrdinal : Integer;
    attribute zeroUpwardImports : Boolean;
    attribute zeroRawMutex : Boolean;
  }

  part def HostCryptoCapPort :> CapabilitySlicePort {
    attribute isolatesStdCrypto : Boolean;
    attribute hermeticPureSchemeSha256 : Boolean;
    attribute hermeticPureSchemeHmac : Boolean;
    attribute hermeticPureSchemeCtrXor : Boolean;
  }

  part def HostEnsembleCapPort :> CapabilitySlicePort {
    attribute isolatesStdEnsemble : Boolean;
    attribute isolatesMtlsNetwork : Boolean;
    attribute isolatesPersistentKeystore : Boolean;
    attribute isolatesUcanSqlite : Boolean;
  }

  part def HostConsoleCapPort :> CapabilitySlicePort {
    attribute isolatesFd0Stdin : Boolean;
    attribute isolatesFd1Stdout : Boolean;
    attribute isolatesFd2Stderr : Boolean;
    attribute monotonicTranscriptLog : Boolean;
  }

  part def HostStorageCapPort :> CapabilitySlicePort {
    attribute isolatesRawStdIoFileOpen : Boolean;
    attribute pureSchemeLexicalPaths : Boolean;
  }

  part def FifteenSlicePhysicalBoundary {
    attribute totalSlices : Integer = 15;
    attribute totalPlanes : Integer = 8;
    attribute globalSccCount : Integer = 0;
    attribute totalZeroEscapeGates : Integer = 29;

    part hostCrypto : HostCryptoCapPort {
      attribute :>> sliceName = "host.crypto";
      attribute :>> sliceOrdinal = 14;
      attribute :>> zeroUpwardImports = true;
      attribute :>> zeroRawMutex = true;
      attribute :>> isolatesStdCrypto = true;
      attribute :>> hermeticPureSchemeSha256 = true;
      attribute :>> hermeticPureSchemeHmac = true;
      attribute :>> hermeticPureSchemeCtrXor = true;
    }

    part hostEnsemble : HostEnsembleCapPort {
      attribute :>> sliceName = "host.ensemble";
      attribute :>> sliceOrdinal = 15;
      attribute :>> zeroUpwardImports = true;
      attribute :>> zeroRawMutex = true;
      attribute :>> isolatesStdEnsemble = true;
      attribute :>> isolatesMtlsNetwork = true;
      attribute :>> isolatesPersistentKeystore = true;
      attribute :>> isolatesUcanSqlite = true;
    }

    part hostConsole : HostConsoleCapPort {
      attribute :>> sliceName = "host.console";
      attribute :>> sliceOrdinal = 13;
      attribute :>> zeroUpwardImports = true;
      attribute :>> zeroRawMutex = true;
      attribute :>> isolatesFd0Stdin = true;
      attribute :>> isolatesFd1Stdout = true;
      attribute :>> isolatesFd2Stderr = true;
      attribute :>> monotonicTranscriptLog = true;
    }

    part hostStorage : HostStorageCapPort {
      attribute :>> sliceName = "host.storage";
      attribute :>> sliceOrdinal = 6;
      attribute :>> zeroUpwardImports = true;
      attribute :>> zeroRawMutex = true;
      attribute :>> isolatesRawStdIoFileOpen = true;
      attribute :>> pureSchemeLexicalPaths = true;
    }
  }
}
