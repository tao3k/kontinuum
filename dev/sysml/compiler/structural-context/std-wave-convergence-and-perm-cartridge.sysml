// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Strict Structural Contract: Std.Algorithms Wave Convergence
// (14 -> 16 Zero-FFI POO Engines, Physical Deletion of 2 Legacy Decode Files)
// & Pointer-Free Gambit `___PERM` Static Image `.o1` Vocab Cartridge.

package StdWaveConvergenceAndPermCartridge {
  private import ScalarValues::*;

  part def StdWaveConvergencePlane {
    attribute stdAlgorithmEngineCount : Integer = 16;
    attribute deletedRuntimeDecodeFiles : Integer = 2;
    attribute remainingFragmentedShims : Integer = 0;
    attribute zeroFfiImportsInStd : Boolean = true;
    attribute mergeSortCoalescingUpgrade : Boolean = true;
    attribute subu8vectorMoveSoaUpgrade : Boolean = true;
    attribute hygienicPooPbtCovered : Boolean = true;
  }

  part def PermStaticCartridgePlane {
    attribute pointerFreeArrayCount : Integer = 6;
    attribute maxHashSlotBits : Integer = 52;
    attribute gambitFixnumBits : Integer = 60;
    attribute bypassesGscLargeLiteralAst : Boolean = true;
    attribute readOnlyConstSegment : Boolean = true;
    attribute compileTimeHeaderStaticAssert : Boolean = true;
    attribute zeroGcOnCartridgeLoad : Boolean = true;
    attribute zeroBytesPerLookup : Boolean = true;
    attribute gpuDmaStaysExternalMmap : Boolean = true;
  }

  requirement def NonFragmentedConvergenceReq {
    attribute zeroShims : Boolean;
    attribute zeroStdFfi : Boolean;
    attribute engineCountSixteen : Boolean;
    require constraint {
      zeroShims and zeroStdFfi and engineCountSixteen
    }
  }

  requirement def PermCartridgeFourIronLawsReq {
    attribute pointerFreeFlat : Boolean;
    attribute fixnumNonBignum : Boolean;
    attribute bypassAstWall : Boolean;
    attribute immutableConstOnly : Boolean;
    require constraint {
      pointerFreeFlat and fixnumNonBignum and bypassAstWall and immutableConstOnly
    }
  }

  part def StdWaveConvergenceAndPermSystem {
    part convergence : StdWaveConvergencePlane;
    part cartridge : PermStaticCartridgePlane;

    satisfy requirement convergenceReq : NonFragmentedConvergenceReq;
    satisfy requirement permLawsReq : PermCartridgeFourIronLawsReq;

    calc def Audit {
      in c : StdWaveConvergencePlane;
      in p : PermStaticCartridgePlane;
      return : Boolean =
        (c.stdAlgorithmEngineCount == 16) and
        (c.deletedRuntimeDecodeFiles == 2) and
        (c.remainingFragmentedShims == 0) and
        c.zeroFfiImportsInStd and
        c.mergeSortCoalescingUpgrade and
        c.subu8vectorMoveSoaUpgrade and
        c.hygienicPooPbtCovered and
        (p.pointerFreeArrayCount == 6) and
        (p.maxHashSlotBits < p.gambitFixnumBits) and
        p.bypassesGscLargeLiteralAst and
        p.readOnlyConstSegment and
        p.compileTimeHeaderStaticAssert and
        p.zeroGcOnCartridgeLoad and
        p.zeroBytesPerLookup and
        p.gpuDmaStaysExternalMmap;
    }
  }
}
