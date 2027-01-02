;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lever H22 — Unified 4-Stage Actor Request Cascade (ADR-0075 Cluster Fabric
;;; Closeout Capstone: `runtime/residency/features/request-cascade/cascade.ss`).
;;;
;;; Seals the distributed off-heap actor fabric (Rounds 5–12, opcodes 1..15) by
;;; composing all four cost-elimination stages in provably optimal precedence
;;; (zero new wire opcode, zero direct FFI imports):
;;;   1. `H17` Exact Single-Flight (`opcode 14`, 64 B) — `64x` compute cut.
;;;   2. `H19` Algebraic Speculative Memo-Tree (`opcode 15`, 32..284 B) — 0 GPU
;;;      draft FLOPs (`W <= 63`, optional `H21` Byte-DFA compaction, `0-ULP`).
;;;   3. `H14b` Root-First Prefix-Affinity + `H20a` Dual-Custody Sink KV Paging
;;;      (`opcode 12`, 48..96 B, skipped `< 512` tokens).
;;;   4. `H15` Cross-Process Branch Steal (`opcode 13`, 96 B, iff queue `>= 2`).
;;;   0. Direct local execution (`local-exec`).
;;;
;;; Grounded in `SingleHostSiliconConcurrencyAndCascadeSafety.lean` Thm 10
;;; and CBMC `silicon-concurrency-and-cascade-c11/harness.c` (`MUTANT_H22_INVERT_ORDER`).

(import :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        :tao3k/kontinuum/runtime/residency/features/request-cascade/single-flight-forest
        :tao3k/kontinuum/runtime/residency/features/request-cascade/spec-memo-tree
        :tao3k/kontinuum/runtime/residency/features/silicon-concurrency/topology)

(export cascade-stage-id->symbol
        select-cluster-cascade-stage
        cluster-cascade-plan
        cluster-cascade-dispatch-local!)

(def (cascade-stage-id->symbol (sid : :fixnum)) => :symbol
  (cond
    ((fx= sid +cascade-single-flight+) 'single-flight)
    ((fx= sid +cascade-memo-graft+)    'memo-graft)
    ((fx= sid +cascade-prefix-route+)  'prefix-route)
    ((fx= sid +cascade-branch-steal+)  'branch-steal)
    (else 'local-exec)))

(def (select-cluster-cascade-stage sf-eligible?: (sfe? : :boolean := #f)
                                   sf-hit?: (sfh? : :boolean := #f)
                                   memo-avail: (ma : :fixnum := 0)
                                   prompt-tokens: (pt : :fixnum := 0)
                                   peer-match-blocks: (pm : :fixnum := 0)
                                   victim-queue-depth: (qd : :fixnum := 0)) => :symbol
  (cascade-stage-id->symbol
    (h22-select-cascade-stage sfe? sfh? ma pt pm qd)))

;; Pure declarative 4-stage cascade plan returning stage symbol, opcode, and
;; optional `H20a` dual-custody sink KV paging plan on `'prefix-route`.
(def (cluster-cascade-plan sf-eligible?: (sfe? : :boolean := #f)
                           sf-hit?: (sfh? : :boolean := #f)
                           memo-avail: (ma : :fixnum := 0)
                           prompt-tokens: (pt : :fixnum := 0)
                           total-kv-pages: (tp : :fixnum := 0)
                           peer-match-blocks: (pm : :fixnum := 0)
                           victim-queue-depth: (qd : :fixnum := 0)
                           audit-0ulp?: (audit? : :boolean := #t)) => :list
  (let* ((sid (h22-select-cascade-stage sfe? sfh? ma pt pm qd))
         (sym (cascade-stage-id->symbol sid))
         (op  (cond
                ((fx= sid +cascade-single-flight+) 14)
                ((fx= sid +cascade-memo-graft+)    15)
                ((fx= sid +cascade-prefix-route+)  12)
                ((fx= sid +cascade-branch-steal+)  13)
                (else 0)))
         (paging (if (and (fx= sid +cascade-prefix-route+) (fx> tp 0))
                   (kv-sink-paging-report tp audit-0ulp?: audit?)
                   #f)))
    `((stage . ,sym)
      (stage-id . ,sid)
      (opcode . ,op)
      (audit-0ulp . ,audit?)
      (memo-avail . ,ma)
      (peer-match-blocks . ,pm)
      (victim-queue-depth . ,qd)
      (kv-paging . ,paging))))

;; Live zero-alloc-friendly single-host cascade entry unifying Stages 1 & 2
;; (H17 warm memo -> H19 seqlock memo graft fused with optional H21 Byte-DFA
;; forced prefix -> Stage 3/4 routing hint or direct local thunk).
(def (cluster-cascade-dispatch-local! (forest : single-flight-forest)
                                      (memo-idx : spec-memo-index)
                                      flight-key32 model-digest (quant-mode : :fixnum)
                                      tail4-u32
                                      forced-u32: (forced-u32 #f)
                                      opaque-top?: (opaque? : :boolean := #f)
                                      deterministic?: (det? : :boolean := #t)
                                      prompt-tokens: (pt : :fixnum := 0)
                                      total-kv-pages: (tp : :fixnum := 0)
                                      peer-match-blocks: (pm : :fixnum := 0)
                                      victim-queue-depth: (qd : :fixnum := 0)
                                      audit-0ulp?: (audit? : :boolean := #t)
                                      is-moe?: (is-moe? : :boolean := #f)
                                      out-memo: (om-opt :? :t := #f)
                                      out-wave: (ow-opt :? :t := #f)
                                      meta4: (m4-opt :? :t := #f))
  (let ((sfe? (single-flight-eligible? opaque? det?)))
    (let-values (((sf-hit? sf-val)
                  (if (and sfe? flight-key32)
                    (single-flight-lookup-memo forest flight-key32)
                    (values #f #f))))
      (if (and sfe? sf-hit?)
        (values 'single-flight sf-val)
        (let-values (((got mv)
                      (if (and tail4-u32 (fx>= (u32vector-length tail4-u32) 4))
                        (spec-memo-graft-adaptive! memo-idx model-digest quant-mode tail4-u32
                                                   is-moe?: is-moe? out-u32: om-opt)
                        (values 0 #f))))
          (let ((nf (if forced-u32 (u32vector-length forced-u32) 0)))
            (if (or (fx> got 0) (fx> nf 0))
              (if (fx> nf 0)
                (let-values (((wl fc mc fmask wv)
                              (h21-compact-draft-wave forced-u32 mv memo-len: got
                                                      out-wave: ow-opt meta4: m4-opt)))
                  (values 'memo-graft (vector wl fc mc fmask wv)))
                (values 'memo-graft (vector got 0 got 0 mv)))
              (let ((plan (cluster-cascade-plan
                            sf-eligible?: sfe? sf-hit?: #f memo-avail: 0
                            prompt-tokens: pt total-kv-pages: tp
                            peer-match-blocks: pm victim-queue-depth: qd
                            audit-0ulp?: audit?)))
                (values (cdr (assq 'stage plan)) plan)))))))))
