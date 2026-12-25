;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic Pure PBT for Constitutional Law 37 (`EG-1a..1e` & `RED-NEG-EG-1..8`):
;;; Expert-Grouped `Q4_0` Weight-Reuse MoE Tiling, Decode-Priority Hot-Core Aging,
;;; Suffix-Polymorphic Multi-Fact Skeleton Drafting, Anti-Shadowing Federation &
;;; EOS-Truncated Wave Convergence.

(import :std/test
        :tao3k/kontinuum/std/lease/expert-grouped-decode-convergence
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-fact-skeleton-drafter)

(export expert-grouped-decode-convergence-pbt-test)

(def (%mock-encode (s : :string)) => :list
  ;; Deterministic word/char-level tokenizer (ZERO hardcoded model IDs!)
  (let ((n (string-length s)))
    (let lp ((i 0) (st 0) (acc '()))
      (cond
        ((fx>= i n)
         (let ((res (if (fx> i st) (cons (substring s st i) acc) acc)))
           (map (lambda (tok)
                  (let hlp ((k 0) (h 2166136261))
                    (if (fx>= k (string-length tok))
                      (fx+ 10 (fxmodulo (fxand h #x3FFFFFFF) 50000))
                      (hlp (fx+ k 1)
                           (fxand (fx* (fxxor h (char->integer (string-ref tok k))) 16777619) #x3FFFFFFF)))))
                (reverse res))))
        ((let ((c (string-ref s i))) (or (char=? c #\:) (char=? c #\;) (char=? c #\,) (char=? c #\newline) (char=? c #\.)))
         (let* ((a1 (if (fx> i st) (cons (substring s st i) acc) acc))
                (a2 (cons (substring s i (fx+ i 1)) a1)))
           (lp (fx+ i 1) (fx+ i 1) a2)))
        ((and (fx> i st) (char=? (string-ref s i) #\space))
         (lp (fx+ i 1) i (cons (substring s st i) acc)))
        (else (lp (fx+ i 1) st acc))))))

(def expert-grouped-decode-convergence-pbt-test
  (test-suite "Law 37: Expert-Grouped Q4_0 Weight-Reuse & Decode Convergence (EG-1a..1e)"
    (test-case "EG-1a: grouped tile packing is exact-coverage, duplicate-free & strictly cuts DRAM reads"
      (let* ((B 8) (K 8) (E 128) (tot-p (fx* B K))
             (ids (make-u32vector tot-p 0))
             (gmap (make-s32vector E -1))
             (meta (make-u32vector 64 0))
             (bks  (make-u32vector 64 0))
             (val  (make-u32vector tot-p 0)))
        ;; 8 tokens sharing 12 experts (high reuse!)
        (do ((b 0 (fx+ b 1))) ((fx>= b B))
          (do ((k 0 (fx+ k 1))) ((fx>= k K))
            (u32vector-set! ids (fx+ (fx* b K) k) (fxmodulo (fx+ k (fxand b 3)) 12))))
        (let-values (((nt1 em1 mt1) (eg-build-group-tile-plan! '(0 1 2 3 4 5 6 7) ids tot-p E gmap meta 0 bks 0 val))
                     ((nt2 em2 mt2) (eg-build-group-tile-plan! '(8 9 10 11) ids tot-p E gmap meta 16 bks 32 val)))
          (check (fx= (fx+ em1 em2) tot-p) => #t)
          (check (fx<= (fxmax mt1 mt2) +eg-group-tile-max-tokens+) => #t)
          (check (fx< (fx+ nt1 nt2) tot-p) => #t)
          (check (eg-grouped-tile-plan-valid? B K tot-p (fx+ em1 em2) 0 (fxmax mt1 mt2) (* 16 8 2816) 2816 #t) => #t)
          ;; RED-NEG-EG-1..3: duplicate, unordered, or tile > 8 fail closed!
          (check (eg-grouped-tile-plan-valid? B K tot-p tot-p 1 4 (* 16 8 2816) 2816 #t) => #f)
          (check (eg-grouped-tile-plan-valid? B K tot-p tot-p 0 4 (* 16 8 2816) 2816 #f) => #f)
          (check (eg-grouped-tile-plan-valid? B K tot-p tot-p 0 9 (* 16 8 2816) 2816 #t) => #f))
        ;; Concrete M2 Pro B=8 witness: 22 grouped reads vs 64 unpacked
        (let ((cnts '(4 4 4 4 4 4 4 4 4 4 3 3 3 3 3 3 1 1 1 1 1 1)))
          (check (eg-total-active-pairs cnts) => 64)
          (check (eg-grouped-weight-passes cnts) => 22))))

    (test-case "EG-1b: decode-priority aging strictly beats prefill & shields decode-warm Tier-1 slots"
      (check (fx< (eg-wave-freq-increment #t 128 32) (eg-wave-freq-increment #f 8 1)) => #t)
      (check (eg-wave-freq-increment #t 128 50) => 1)
      (check (eg-wave-freq-increment #f 8 2) => 6)
      ;; RED-NEG-EG-4: prefill NEVER evicts decode-warm slot even with higher freq!
      (check (eg-decode-priority-can-promote? #t 128 #t 200 1 2 5 10 #f) => #f)
      ;; Decode wave CAN promote over quiesced non-pinned cold slot!
      (check (eg-decode-priority-can-promote? #f 8 #f 12 4 2 5 10 #f) => #t)
      ;; PW-1c quiescence still strictly enforced!
      (check (eg-decode-priority-can-promote? #f 8 #f 12 4 2 11 10 #f) => #f)
      ;; Aging preserves rank & positivity
      (check (eg-age-slot-freq 1) => 1)
      (check (eg-age-slot-freq 64) => 32)
      (check (fx<= (eg-age-slot-freq 10) (eg-age-slot-freq 64)) => #t))

    (test-case "EG-1c: suffix-polymorphic short-lead, Mode 2 chaining, Mode 3 space-cap, Mode 4 mid-phrase"
      (let* ((drv  (create-epistemic-fact-skeleton-drafter active-tenant: "t1" has-rec?: #f has-moe?: #t))
             (raw  "Baseline: reactor bus voltage is 340 Volts; coolant flow rate is 14.5 mg/s.")
             (toks (make-s32vector 16 0))
             (pars (make-s32vector 16 -1)))
        (check (epistemic-fact-skeleton-index-focal-node! drv "t1" #t #f #f raw %mock-encode) => #t)
        ;; RED-NEG-EG-5: defeated or foreign node blocked!
        (check (epistemic-fact-skeleton-index-focal-node! drv "t1" #t #t #f raw %mock-encode) => #f)
        (check (epistemic-fact-skeleton-index-focal-node! drv "foreign" #t #f #f raw %mock-encode) => #f)
        (epistemic-fact-skeleton-begin-turn! drv)
        ;; Mode 1: turn-0 proposes multi-branch root including 2-word short-lead `Bus voltage:`!
        (let-values (((n0 br0 src0) (epistemic-fact-skeleton-propose-tree! drv 999 toks pars 8)))
          (check src0 => 'fact-skeleton-turn0)
          (check (fx>= n0 4) => #t)
          (check (fx>= br0 1) => #t)
          (check (s32vector-ref pars 0) => -1)
          (do ((i 1 (fx+ i 1))) ((fx>= i n0))
            (check (and (fx>= (s32vector-ref pars i) 0) (fx< (s32vector-ref pars i) i)) => #t)))
        ;; Advance turn-step > 0 and test Mode 4 mid-phrase on 2nd word `" bus"`!
        (let* ((bus-tok (car (%mock-encode " bus")))
               (obs     (make-s32vector 1 bus-tok)))
          (epistemic-fact-skeleton-observe-committed! drv obs 1)
          (let-values (((nm _brm srcm) (epistemic-fact-skeleton-propose-tree! drv bus-tok toks pars 12)))
            (check srcm => 'fact-skeleton-prefix)
            (check (fx>= nm 4) => #t)))
        ;; Mode 2: copula `:` chains value + `;` + next fact's space-cap-lead!
        (let ((colon (car (%mock-encode ":"))))
          (let-values (((nc _brc srcc) (epistemic-fact-skeleton-propose-tree! drv colon toks pars 16)))
            (check srcc => 'fact-skeleton-copula)
            (check (fx>= nc 6) => #t)))))

    (test-case "EG-1d & EG-1e: anti-shadowing, EOS truncation & local promote / gossip k>=8 separation"
      ;; RED-NEG-EG-6: shallow suffix (len<=3, depth<=2) never shadows longer FactSkeleton!
      (check (eg-arbitrate-anti-shadowing 1 2 1 8) => 'fact-skeleton)
      (check (eg-arbitrate-anti-shadowing 1 3 2 7) => 'fact-skeleton)
      ;; Deep or longer suffix wins; Trace-JIT always wins!
      (check (eg-arbitrate-anti-shadowing 1 6 4 5) => 'suffix)
      (check (eg-arbitrate-anti-shadowing 8 6 4 8) => 'trace-jit)
      ;; RED-NEG-EG-7: EOS truncation caps wave strictly at `eosIdx + 2`!
      (check (eg-eos-truncated-wave-width 16 15 2) => 4)
      (check (eg-eos-truncated-wave-width 16 15 #f) => 16)
      ;; RED-NEG-EG-8: local promoteHits=1 requires greedy+0-ULP; gossip ALWAYS requires k>=8!
      (check (eg-local-trace-jit-promote-allowed? #t #t 1 1) => #t)
      (check (eg-local-trace-jit-promote-allowed? #f #t 1 1) => #f)
      (check (eg-local-trace-jit-promote-allowed? #t #f 1 1) => #f)
      (check (eg-gossip-frame-export-allowed? #t 1 8) => #f)
      (check (eg-gossip-frame-export-allowed? #t 8 8) => #t)
      (check (eg-gossip-frame-export-allowed? #f 12 8) => #f)
      (check (eg-system-certified? #t #t 0 0 0 0 0 0) => #t)
      (check (eg-system-certified? #t #t 1 0 0 0 0 0) => #f))))
