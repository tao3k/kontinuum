;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Closed-Loop Escape-Velocity Orchestrator & Sealed POO Contract for Dual-Plane
;;; EMMU Arena (`runtime/emmu-kv/epistemic-arena-escape.ss`).
;;;
;;; Extracted from `epistemic-arena.ss` per Vyzo `26.02` modular style while
;;; preserving 100% export and `.o1` struct ABI parity in the facade.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/std/algorithms/interval-pruner
        :tao3k/kontinuum/runtime/emmu-kv/spec-memo-index
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  +emmu-max-capacity+
  +emmu-ghost-max-hamming+
  %emmu-escape-execute-core!
  EpistemicArenaContract.
  epistemic-arena-sealed?)

(def +emmu-max-capacity+ (arithmetic-shift 1 22))
(def +emmu-ghost-max-hamming+ 128)

(def (%emmu-finite-fl? x)
  (and (flonum? x) (flfinite? x)))

;; Closed-Loop Escape-Velocity Orchestrator (`REQ-EMMU-15..16`):
;; Pure Scheme orchestration calling `Std.Algorithms` `interval-pruner-prune!`
;; (`IntervalBoundPruner.`) — 0 C FFI!
(def (%emmu-escape-execute-core!
       snapshot-fn ghost-scan-fn s32-slab qg16 qa-f32 p-u32 p-f64
       out-kept out-u32-14 out-f64-3) => :fixnum
  (if (or (not (u32vector? p-u32)) (fx< (u32vector-length p-u32) 18)
          (not (f64vector? p-f64)) (fx< (f64vector-length p-f64) 3)
          (not (u32vector? out-u32-14)) (fx< (u32vector-length out-u32-14) 14)
          (not (f64vector? out-f64-3)) (fx< (f64vector-length out-f64-3) 3))
    0
    (let* ((req-dom      (u32vector-ref p-u32 0))
           (slot         (u32vector-ref p-u32 1))
           (req-fast     (u32vector-ref p-u32 2))
           (allow-b      (u32vector-ref p-u32 3))
           (allow-a      (u32vector-ref p-u32 4))
           (req-w        (u32vector-ref p-u32 5))
           (is-moe       (u32vector-ref p-u32 6))
           (moe-k        (u32vector-ref p-u32 7))
           (moe-uniq     (u32vector-ref p-u32 8))
           (exp-acc      (u32vector-ref p-u32 9))
           (b-shared     (* (u32vector-ref p-u32 10) 1024))
           (b-expert     (* (u32vector-ref p-u32 11) 1024))
           (total-toks   (u32vector-ref p-u32 12))
           (cand-elide   (u32vector-ref p-u32 13))
           (cand-jump    (u32vector-ref p-u32 14))
           (pf-total     (u32vector-ref p-u32 15))
           (pf-reused    (u32vector-ref p-u32 16))
           (s32-nblocks  (u32vector-ref p-u32 17))
           (s32-nsink    (if (fx> (u32vector-length p-u32) 18) (u32vector-ref p-u32 18) 4))
           (s32-nlocal   (if (fx> (u32vector-length p-u32) 19) (u32vector-ref p-u32 19) 32))
           (s32-thresh   (f64vector-ref p-f64 0))
           (cal-raw-tps  (f64vector-ref p-f64 1))
           (tgt-eff-tps  (f64vector-ref p-f64 2)))
      (if (or (fx<= req-dom 0) (fx<= total-toks 0)
              (not (%emmu-finite-fl? s32-thresh))
              (not (%emmu-finite-fl? cal-raw-tps))
              (not (%emmu-finite-fl? tgt-eff-tps))
              (fl<= cal-raw-tps 0.0)
              (fl< tgt-eff-tps 0.0))
        0
        (let* ((t0 (host-clock-now-s))
               ;; 1-2. Single atomic Plane-A + Firewall + Verified snapshot (eliminates 4-lock TOCTOU!)
               (snap        (snapshot-fn slot req-dom))
               (quar        (vector-ref snap 0))
               (eff-fast    (if (and (not (fx= req-fast 0)) (fx= quar 0)) 1 0))
               (slot-ok     (vector-ref snap 1))
               (tenant-ok   (vector-ref snap 2))
               (dred-clean  slot-ok)
               (verified-ms (vector-ref snap 3))
               ;; 3. 128-bit Ghost-Resonance scan
               (ghost-hit
                (if (and (u8vector? qg16) (fx>= (u8vector-length qg16) 16))
                  (let ((gout (make-u32vector 5 0)))
                    (if (and (fx= (ghost-scan-fn qg16 req-dom 32 gout) 1)
                             (not (fx= (u32vector-ref gout 0) 0)))
                      1 0))
                  0))
               ;; 4. Columnar Super32 NEON exact attention block pruning
               (s32-elig 0)
               (s32-pruned 0)
               (s32-kept 0)
               (s32-ok
                (if (and s32-slab (f32vector? qa-f32) (fx> (f32vector-length qa-f32) 0)
                         (u32vector? out-kept) (fx> s32-nblocks 0)
                         (fx>= (u32vector-length out-kept) s32-nblocks))
                  (let ((ps5 (make-u32vector 5 0)))
                    (if (fx= (interval-pruner-prune!
                              s32-slab qa-f32 s32-nblocks req-dom
                              s32-nsink s32-nlocal s32-thresh out-kept ps5)
                             1)
                      (begin
                        (set! s32-elig   (u32vector-ref ps5 1))
                        (set! s32-kept   (u32vector-ref ps5 2))
                        (set! s32-pruned (u32vector-ref ps5 3))
                        #t)
                      #f))
                  #t)))
          (if (not s32-ok)
            0
            (let* (;; 5. MoE-bounded CopySpec draft window
                   (w0 (smt-choose-draft-len req-w +smt-index-max-draft+
                                             (if (fx= is-moe 0) 0 1)
                                             b-shared b-expert moe-uniq moe-k
                                             (if (fx> exp-acc 0) exp-acc 1)))
                   (chosen-w (if (fx= w0 0) 1 w0))
                   ;; 6. Formally verified Plane-B & Plane-A admission
                   (can-b (and (not (fx= allow-b 0))
                               (fx= verified-ms 1)
                               (fx= quar 0)
                               (fx= dred-clean 1)
                               (fx= tenant-ok 1)
                               (fx= eff-fast 1)))
                   (can-a (and (not (fx= allow-a 0))
                               (fx= dred-clean 1)
                               (fx= tenant-ok 1)
                               (fx>= chosen-w 1)
                               (fx<= chosen-w +smt-index-max-draft+)))
                   (elided (if can-b cand-elide 0))
                   (jump   (if can-a cand-jump 0))
                   (saved  (fx+ elided jump))
                   (resid  (if (fx> total-toks saved) (fx- total-toks saved) 1))
                   ;; 7. Honest dual-metric accounting
                   (ctrl-us  (fl* (fl- (host-clock-now-s) t0) 1e6))
                   (neural-s (fl/ (exact->inexact resid) cal-raw-tps))
                   (tot-s    (fl+ neural-s (fl* ctrl-us 1e-6)))
                   (emitted  (if (fx> total-toks elided) (fx- total-toks elided) 1))
                   (raw-tps  (fl/ (exact->inexact emitted) tot-s))
                   (eff-tps  (fl/ (exact->inexact total-toks) tot-s))
                   (pf-bps   (if (fx> pf-total 0)
                               (quotient (* (fxmin pf-reused pf-total) 10000) pf-total)
                               0))
                   (admitted (if (and (fx= tenant-ok 1) (fx= dred-clean 1)) 1 0))
                   (ev-met   (if (and (fx= admitted 1) (fl>= eff-tps tgt-eff-tps)) 1 0)))
              (u32vector-set! out-u32-14 0  admitted)
              (u32vector-set! out-u32-14 1  eff-fast)
              (u32vector-set! out-u32-14 2  (if can-b 1 0))
              (u32vector-set! out-u32-14 3  (if can-a 1 0))
              (u32vector-set! out-u32-14 4  chosen-w)
              (u32vector-set! out-u32-14 5  elided)
              (u32vector-set! out-u32-14 6  jump)
              (u32vector-set! out-u32-14 7  resid)
              (u32vector-set! out-u32-14 8  pf-bps)
              (u32vector-set! out-u32-14 9  s32-elig)
              (u32vector-set! out-u32-14 10 s32-pruned)
              (u32vector-set! out-u32-14 11 s32-kept)
              (u32vector-set! out-u32-14 12 ev-met)
              (u32vector-set! out-u32-14 13 ghost-hit)
              (f64vector-set! out-f64-3 0 raw-tps)
              (f64vector-set! out-f64-3 1 eff-tps)
              (f64vector-set! out-f64-3 2 ctrl-us)
              1)))))))

(.def (EpistemicArenaContract. self)
  contract-version:     'runtime-emmu-epistemic-arena-contract
  max-capacity:         +emmu-max-capacity+
  ghost-max-hamming:    +emmu-ghost-max-hamming+
  quarantine-threshold: 2
  disjoint-planes?:     #t)

(force-object EpistemicArenaContract.)

(def (epistemic-arena-sealed?) => :boolean
  (and (eq? (.@ EpistemicArenaContract. contract-version) 'runtime-emmu-epistemic-arena-contract)
       (fx= (.@ EpistemicArenaContract. max-capacity) +emmu-max-capacity+)
       (fx= (.@ EpistemicArenaContract. ghost-max-hamming) +emmu-ghost-max-hamming+)
       (fx= (.@ EpistemicArenaContract. quarantine-threshold) 2)
       (eq? (.@ EpistemicArenaContract. disjoint-planes?) #t)))
