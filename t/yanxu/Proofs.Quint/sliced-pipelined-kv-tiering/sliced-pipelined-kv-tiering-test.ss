;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/kontinuum/init Proofs.Quint))
(export sliced-pipelined-kv-tiering-test)

(def sliced-pipelined-kv-tiering-test
  (test-suite "Proofs.Quint sliced-pipelined-kv-tiering descriptor contract"
    (test-case "descriptor exposes ADR-0013 Stage 3A Quint Spec #23 files and 8 invariants"
      (def desc (.get (.get Proofs.Quint sliced-pipelined-kv-tiering) descriptor))
      (check (.get desc model-id) => 'sliced-pipelined-kv-tiering)
      (check (.get desc spec-file)
             => "dev/proofs/quint/sliced-pipelined-kv-tiering/sliced_pipelined_kv_tiering.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/sliced-pipelined-kv-tiering/sliced_pipelined_kv_tiering_adversarial.qnt")
      (check (length (.get desc invariants)) => 8)
      (check (and (memq 'invExactHbmRefConservation (.get desc invariants)) #t) => #t)
      (check (and (memq 'invExactDramRefConservation (.get desc invariants)) #t) => #t)
      (check (and (memq 'invNoPrematureMirrorPublish (.get desc invariants)) #t) => #t)
      (check (and (memq 'invNoUseBeforeSliceComplete (.get desc invariants)) #t) => #t)
      (check (and (memq 'invCopiedPrefixBitExact (.get desc invariants)) #t) => #t)
      (check (and (memq 'invMutualExclusionOffloadRestore (.get desc invariants)) #t) => #t)
      (check (and (memq 'invVictimWaveItlBounded (.get desc invariants)) #t) => #t)
      (check (and (memq 'invNoViolations (.get desc invariants)) #t) => #t))))
