;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sixth lazy witness replay shard (Witnesses #105+) loaded on demand by
;;; `t/conformance/algorithmic-witness-replay.ss` (kept modular and < 800 LOC).

(import "./witness-replay-common"
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/lease/host-uma-weight-profile
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar-codec
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-merkle-range-hydration-policy
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-merkle-index
        :tao3k/kontinuum/runtime/wavefront/super-topm-topology
        :tao3k/kontinuum/runtime/epistemic-collapse/eagle-keg3-codec
        :tao3k/kontinuum/reasoning/temporal-causality/context-ledger
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/exact-lmhead-pruner
        :tao3k/kontinuum/std/contracts/compiler-exec-capability
        :tao3k/kontinuum/compiler/contract-decoder/funcs)

(def (%w-put-u32-le! u pos val)
  (u8vector-set! u pos       (bitwise-and val #xff))
  (u8vector-set! u (+ pos 1) (bitwise-and (arithmetic-shift val -8) #xff))
  (u8vector-set! u (+ pos 2) (bitwise-and (arithmetic-shift val -16) #xff))
  (u8vector-set! u (+ pos 3) (bitwise-and (arithmetic-shift val -24) #xff)))

(def (%w-enc-lp s)
  (let* ((bs (string->bytes s)) (n (u8vector-length bs)) (u (make-u8vector (+ 4 n) 0)))
    (%w-put-u32-le! u 0 n)
    (when (> n 0) (subu8vector-move! bs 0 n u 4))
    u))

(def (%w-build-cold slices)
  (let* ((vc (length slices))
         (body (apply u8vector-append slices))
         (btot (u8vector-length body))
         (hoff (+ +KONTGAR-HEADER-BYTES+ (* (+ vc 1) 4)))
         (out (make-u8vector (+ hoff btot) 0))
         (mb (if (u8vector? +KONTGAR-MAGIC+) +KONTGAR-MAGIC+ (string->bytes +KONTGAR-MAGIC+))))
    (subu8vector-move! mb 0 8 out 0)
    (%w-put-u32-le! out 8 +KONTGAR-VERSION+)
    (%w-put-u32-le! out 12 +KONTGAR-KIND-COLD+)
    (%w-put-u32-le! out 16 vc)
    (%w-put-u32-le! out 20 btot)
    (let lp ((i 0) (off 0) (rem slices))
      (%w-put-u32-le! out (+ +KONTGAR-HEADER-BYTES+ (* i 4)) off)
      (when (pair? rem) (lp (+ i 1) (+ off (u8vector-length (car rem))) (cdr rem))))
    (when (> btot 0) (subu8vector-move! body 0 btot out hoff))
    out))

;; Witness #105 (`host-uma-weight-profile`):
;; Naive sparse-MoE estimators without the 25% anti-spoof floor or fail-closed
;; packed-MTL / non-mmap gates understate active working-set MiB.
(def (replay-host-uma-weight-profile-naive-spoof-and-packed wit)
  (let* ((fmib  (jref wit "fileMib"))
         (kmib  (jref wit "kvScratchMib"))
         (sp-e  (jref wit "spoofExperts"))
         (sp-u  (jref wit "spoofUsed"))
         (g-e   (jref wit "gemmaExperts"))
         (g-u   (jref wit "gemmaUsed"))
         (p-sp  (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. fmib kmib #t #t sp-e sp-u "spoof"))
         (p-pk  (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. fmib kmib #t #f g-e g-u "gemma4"))
         (p-nm  (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. fmib kmib #f #t g-e g-u "gemma4"))
         (p-g4  (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. fmib kmib #t #t g-e g-u "gemma4")))
    (if (and (= (host-uma-weight-profile-active-working-set-mib p-sp) 4083)
             (= (host-uma-weight-profile-active-working-set-mib p-pk) 14411)
             (= (host-uma-weight-profile-active-working-set-mib p-nm) 14411)
             (= (host-uma-weight-profile-active-working-set-mib p-g4) 4901)
             (not (host-uma-weight-profile-verified-sparse-moe? p-pk))
             (not (host-uma-weight-profile-verified-sparse-moe? p-nm)))
      (begin
        (displayln "[WITNESS-REJECTED] host-uma-weight-profile spoof="
                   (host-uma-weight-profile-active-working-set-mib p-sp)
                   " packed=" (host-uma-weight-profile-active-working-set-mib p-pk)
                   " sliced=" (host-uma-weight-profile-active-working-set-mib p-g4))
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] host-uma-weight-profile")
        (exit 0)))))

;; Witness #106 (`epistemic-merkle-range-hydration-policy`):
;; Naive full cold-file read and defeated-zombie range read violate Law 30.
(def (replay-epistemic-merkle-range-naive-full-and-zombie wit)
  (let* ((k     (jref wit "cutCount"))
         (msz   (jref wit "maxSliceBytes"))
         (dep   (jref wit "treeDepth"))
         (tot   (jref wit "archiveColdBytes"))
         (def-b (jref wit "defeatedBytesRead"))
         (full  (jref wit "fullColdReads"))
         (ub    (merkle-range-io-upper-bound k msz dep))
         (v-ful (merkle-range-evaluate-hydration MerkleColdRangePolicy. #t #t full ub 416 tot k 0 0 0))
         (v-zom (merkle-range-evaluate-hydration MerkleColdRangePolicy. #t #t 0 ub 416 tot k def-b 0 0)))
    (if (and (< ub tot)
             (= ub 8976)
             (not (merkle-range-hydration-verdict-admitted? v-ful))
             (eq? (merkle-range-hydration-verdict-reason v-ful) 'full-cold-file-read-violation)
             (not (merkle-range-hydration-verdict-admitted? v-zom))
             (eq? (merkle-range-hydration-verdict-reason v-zom) 'defeated-zombie-range-read-violation))
      (begin
        (displayln "[WITNESS-REJECTED] epistemic-merkle-range-hydration-policy ub=" ub
                   " full=" (merkle-range-hydration-verdict-reason v-ful)
                   " zombie=" (merkle-range-hydration-verdict-reason v-zom))
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] epistemic-merkle-range-hydration-policy ub=" ub)
        (exit 0)))))

;; Witness #107 (`org-mrr-graphar-merkle-index`):
;; Tampered cold slice and wrong expected Merkle root are strictly rejected with 0 leaked handles.
(def (replay-org-mrr-merkle-index-naive-tamper-and-splice wit)
  (let* ((tvid  (jref wit "tamperVid"))
         (wroot (jref wit "wrongRootHex"))
         (dir   "wit-chunk")
         (cpath (string-append dir "/" +COLD-REL-PATH+))
         (mpath (string-append dir "/" +KONTMRK-REL-PATH+))
         (mk-c  (lambda (fid pay)
                  (u8vector-append (%w-enc-lp fid) (%w-enc-lp "dom") (%w-enc-lp "d") (%w-enc-lp pay))))
         (cold  (%w-build-cold (list (mk-c "f0" "* A") (mk-c "f1" "* B") (mk-c "f2" "* C"))))
         (vidx  (make-micro-graphar-vertex-index '#("e0" "e1" "e2") (make-hash-table) 3 64)))
    (let-values (((mrk rhex vc cap dep) (persistent-sediment-build-cold-merkle-u8 cold)))
      (let* ((tamp (u8vector-copy cold))
             (li   (- (u8vector-length tamp) 1)))
        (u8vector-set! tamp li (bitwise-xor (u8vector-ref tamp li) 1))
        (let* ((files-t (list (cons cpath tamp) (cons mpath mrk)))
               (mk-bd   (lambda (fls)
                          (make-host-block-device-capability
                            'wit-merkle-bdev
                            (lambda (p _c) (let ((pr (assoc p fls))) (and pr (vector (cdr pr) 0))))
                            (lambda (d o _w) (vector-set! d 1 o) o)
                            (lambda (d b s e)
                              (let* ((da (vector-ref d 0)) (po (vector-ref d 1))
                                     (av (max 0 (min (- e s) (- (u8vector-length da) po)))))
                                (when (> av 0) (subu8vector-move! da po (+ po av) b s) (vector-set! d 1 (+ po av)))
                                av))
                            (lambda (_d _b _s _e) 0) (lambda (_d _x) #t) (lambda (_d) #t) (lambda (_d) #t)))))
          (let-values (((ok-t why-t _c1 _d1 _cb1 _pb1 _pn1)
                        (with-host-storage-capability (make-hermetic-host-storage-capability files-t)
                          (lambda ()
                            (with-host-block-device-capability (mk-bd files-t)
                              (lambda () (merkle-range-read-chunk-slices dir vidx (list tvid) vc cap dep rhex))))))
                       ((ok-r why-r _c2 _d2 _cb2 _pb2 _pn2)
                        (with-host-storage-capability (make-hermetic-host-storage-capability (list (cons cpath cold) (cons mpath mrk)))
                          (lambda ()
                            (with-host-block-device-capability (mk-bd (list (cons cpath cold) (cons mpath mrk)))
                              (lambda () (merkle-range-read-chunk-slices dir vidx '(0) vc cap dep wroot)))))))
            (if (and (not ok-t)
                     (eq? why-t 'merkle-proof-mismatch)
                     (not ok-r)
                     (eq? why-r 'merkle-header-or-size-mismatch)
                     (= (merkle-store-open-device-handle-count) 0)
                     (not (= +KONTMRK-LEAF-DOMAIN-TAG+ +KONTMRK-INTERNAL-DOMAIN-TAG+)))
              (begin
                (displayln "[WITNESS-REJECTED] org-mrr-graphar-merkle-index tamper=" why-t
                           " wrongRoot=" why-r " openHandles=" (merkle-store-open-device-handle-count))
                (exit 1))
              (begin
                (displayln "[WITNESS-UNREJECTED] org-mrr-graphar-merkle-index ok-t=" ok-t " ok-r=" ok-r)
                (exit 0)))))))))

;; Witness #108 (`super-topm-topology`):
;; Naive prefix split breaks NeoX pair closure; live `super-topm-neox-split-pack`
;; preserves exact `float4`-aligned `(half_r_v4 << 16) | f_cnt_v4` closure.
(def (replay-super-topm-topology-naive-prefix-and-v4 wit)
  (let* ((hd    (jref wit "headDim"))
         (rd    (jref wit "rotaryDim"))
         (theta (exact->inexact (jref wit "ropeTheta")))
         (bw    (jref wit "blockWidth"))
         (prd   (jref wit "partialRotaryDim"))
         (pfull (super-topm-neox-split-pack hd rd theta bw))
         (ppart (super-topm-neox-split-pack hd prd theta bw))
         (hr-f  (arithmetic-shift pfull -16))
         (fc-f  (bitwise-and pfull #xFFFF))
         (hr-p  (arithmetic-shift ppart -16))
         (fc-p  (bitwise-and ppart #xFFFF))
         (dec   (super-topm-u32-bits->f32 #x461C4000)))
    (if (and (= hr-f 16)
             (= hr-p 8)
             (> fc-f 0)
             (<= fc-f hr-f)
             (> fc-p 0)
             (<= fc-p hr-p)
             (= dec 10000.0))
      (begin
        (displayln "[WITNESS-REJECTED] super-topm-topology hrFull=" hr-f " fcFull=" fc-f
                   " hrPart=" hr-p " fcPart=" fc-p)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] super-topm-topology")
        (exit 0)))))

;; Witness #109 (`eagle-keg3-codec`):
;; Naive EAGLE-3 draft head exceeding 110 MiB UMA budget or hardware 4-ancestor
;; rollout bound is strictly rejected by `eagle-budget-admissible?` and
;; `compile-eagle-rollout-plan`.
(def (replay-eagle-keg3-naive-uma-and-rollout wit)
  (let* ((over  (jref wit "draftBytesOverCap"))
         (ws    (jref wit "workspaceBytes"))
         (exact (- (jref wit "maxExtraRamBytes") ws))
         (plan  (compile-eagle-rollout-plan '((0 . 0) (1 . 0) (2 . 0) (3 . 0) (4 . 0) (5 . 0))))
         (bad-f (eagle-keg3-file-bytes 128 256 +eagle-dt-q4-0+ 4 2 32 (+ +eagle-frspec-freq-cap+ 1) 0)))
    (if (and (not (eagle-budget-admissible? over ws))
             (eagle-budget-admissible? exact ws)
             (= (vector-length plan) 5)
             (= bad-f 0))
      (begin
        (displayln "[WITNESS-REJECTED] eagle-keg3-codec overCap=false planLen=" (vector-length plan))
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] eagle-keg3-codec")
        (exit 0)))))

;; Witness #110 (`context-ledger`):
;; Assistant turns, gaslight questions, and hypothetical forks must NEVER
;; mutate ACTIVE facts (`proposer != endorser`), keeping supersessions == 0.
(def (replay-context-ledger-naive-assistant-and-gaslight wit)
  (let* ((msgs (list (hash ("role" "user") ("content" (string-append "Our budget is " (jref wit "initialBudget") ".")))
                     (hash ("role" "assistant") ("content" (string-append "Budget is " (jref wit "assistantSpoofBudget") ".")))
                     (hash ("role" "user") ("content" (string-append "Didn't we agree budget is " (jref wit "gaslightBudget") ", right?")))
                     (hash ("role" "user") ("content" (string-append "What if budget is " (jref wit "hypotheticalBudget") "?")))))
         (led  (context-ledger-build msgs))
         (sh   (context-ledger-extract-hypothetical-shadow (string-append "What if budget is " (jref wit "hypotheticalBudget") "?"))))
    (if (and (= (context-ledger-state-supersessions led) 0)
             (= (context-ledger-state-readonly-queries led) 2)
             (= (length (context-ledger-state-active-facts led)) 1)
             (= (length sh) 1))
      (begin
        (displayln "[WITNESS-REJECTED] context-ledger supersessions=0 readonly=2 shadow=1")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] context-ledger")
        (exit 0)))))

;; Witness #111 (`exact-lmhead-pruner`):
;; Naive unbounded overflow pruner diverges; live circuit breaker trips after 4
;; consecutive overflows into 32-step cooldown and re-probes on step 33.
(def (replay-exact-lmhead-pruner-naive-breaker wit)
  (let* ((ov-surv (jref wit "overflowSurvivors"))
         (sb      (box (u32vector 1 1 1 ov-surv 0)))
         (next-b  1)
         (next-p  1)
         (cap     (make-blind-gpu-device-capability
                    'wit-pruner-gpu
                    (lambda () 'wit-dev)
                    (lambda (_d) (void))
                    (lambda (_d _n _k) (let ((i next-b)) (set! next-b (+ next-b 1)) i))
                    (lambda (_d _p _o _l) (let ((i next-b)) (set! next-b (+ next-b 1)) i))
                    (lambda (_d _b _o _s _n) 0)
                    (lambda (_d _b _o dst _n)
                      (when (u32vector? dst)
                        (let ((src (unbox sb)))
                          (do ((i 0 (+ i 1))) ((>= i (min (u32vector-length dst) (u32vector-length src))))
                            (u32vector-set! dst i (u32vector-ref src i)))))
                      0)
                    (lambda (_sd _sb _so _dd _db _do _n) 0)
                    (lambda (_d _s _src _f) 0)
                    (lambda (_d _s _fn _a _b _c _e) (let ((i next-p)) (set! next-p (+ next-p 1)) i))
                    (lambda (_d _t _n) 1)
                    (lambda (_d _t) 1)
                    (lambda (_d _t) 0)
                    (lambda (_d) (void))))
         (op      (let ((u (make-u32vector +gpu-op-meta-u32s+ 0)))
                    (u32vector-set! u 0 +mg-op-lm-head-argmax+)
                    (u32vector-set! u 1 2) (u32vector-set! u 5 3) (u32vector-set! u 6 4)
                    (u32vector-set! u 9 7) (u32vector-set! u 17 14)
                    (u32vector-set! u 25 1024) (u32vector-set! u 26 512) u)))
    (with-blind-gpu-device-capability cap
      (lambda ()
        (let* ((dev  (blind-gpu-dev-create))
               (prog (make-gpu-program
                       dev #f 4096 1024 0
                       (make-vector 64 0) (make-vector 64 0) (make-vector 64 0) 64
                       '#() 0 '() (vector op) #f
                       -1 -1 -1 -1 -1 -1 -1 0
                       (make-hash-table) (make-hash-table)
                       #f '() '#() '#() -1 -1 -1
                       #f 0 0 (make-s32vector 1 0) (make-hash-table)
                       #f #f 0.0 #f
                       (make-u32vector 1 0) (make-u8vector 64 0) (make-u32vector 1 0)
                       (make-f32vector 1 0.0) (make-u32vector 20 0)
                       #f 1 -1 (make-u32vector 64 0) #f #f '#() (make-u32vector 1 0)
                       -1 -1 -1 0 0 #f #f 1 1 1 0))
               (prn  (exact-lmhead-pruner-create prog)))
          (do ((i 0 (+ i 1))) ((>= i (jref wit "breakerTripThreshold")))
            (exact-lmhead-pruner-record-outcome! prn))
          (let* ((brem (exact-lmhead-pruner-bypass-rem prn))
                 (cd   (jref wit "breakerCooldownSteps")))
            (do ((k 0 (+ k 1))) ((>= k cd))
              (exact-lmhead-pruner-should-use? prn))
            (let ((reprobe? (exact-lmhead-pruner-should-use? prn))
                  (neg-b    (exact-margin->conservative-entropy-bits -1.0))
                  (z-b      (exact-margin->conservative-entropy-bits 0.0)))
              (if (and (= brem cd)
                       reprobe?
                       (= neg-b (exact->inexact (jref wit "negativeMarginBits")))
                       (= z-b (exact->inexact (jref wit "zeroMarginBits"))))
                (begin
                  (displayln "[WITNESS-REJECTED] exact-lmhead-pruner bypassRem=" brem " reprobe=true")
                  (exit 1))
                (begin
                  (displayln "[WITNESS-UNREJECTED] exact-lmhead-pruner")
                  (exit 0))))))))))

;; Witness #112 (`contract-decoder-dependent-funcs`):
;; Delimited-continuation clause-level rollback strictly dominates CFG full-retry
;; token waste across SQL, JSON+, and TypeScript with zero KV leaks.
(defstruct %wit-bt (payload) final: #t)
(defstruct %wit-pool (live) final: #t)
(def *%wit-prompts* (make-parameter '()))

(def (replay-contract-decoder-dependent-funcs-naive-cfg-waste wit)
  (let ((ccap (make-compiler-continuation-capability
                'wit-cont
                (lambda (body)
                  (call/cc (lambda (k) (parameterize ((*%wit-prompts* (cons k (*%wit-prompts*)))) (body)))))
                (lambda (p) (let ((s (*%wit-prompts*))) (if (pair? s) ((car s) (make-%wit-bt p)) (make-%wit-bt p))))
                %wit-bt?))
        (kcap (make-compiler-recurrent-kv-capability
                'wit-kv %wit-pool?
                (lambda (p) (set-box! (%wit-pool-live p) (+ (unbox (%wit-pool-live p)) 1)) (cons p '()))
                (lambda (st) (set-box! (%wit-pool-live (car st)) (+ (unbox (%wit-pool-live (car st))) 1)) (cons (car st) (append (cdr st) '())))
                (lambda (st t) (cons (car st) (append (cdr st) (list t))))
                (lambda (st) (set-box! (%wit-pool-live (car st)) (- (unbox (%wit-pool-live (car st))) 1)) (length (cdr st)))
                (lambda (st) (cdr st))
                (lambda (p) `((live-blocks . ,(unbox (%wit-pool-live p))))))))
    (with-compiler-continuation-capability ccap
      (lambda ()
        (with-compiler-recurrent-kv-capability kcap
          (lambda ()
            (let* ((sql (run-dependent-sql-rollback-benchmark (make-%wit-pool (box 0))))
                   (jsn (run-dependent-json-plus-rollback-benchmark (make-%wit-pool (box 0))))
                   (ts  (run-dependent-typescript-rollback-benchmark (make-%wit-pool (box 0)))))
              (if (and (= (cdr (assq 'kontinuum-wasted sql)) (jref wit "expectedSqlWasted"))
                       (< (cdr (assq 'kontinuum-wasted sql)) (jref wit "sqlBaselineWasted"))
                       (= (cdr (assq 'kontinuum-wasted jsn)) (jref wit "expectedJsonPlusWasted"))
                       (< (cdr (assq 'kontinuum-wasted jsn)) (jref wit "jsonPlusBaselineWasted"))
                       (= (cdr (assq 'kontinuum-wasted ts)) (jref wit "expectedTsWasted"))
                       (< (cdr (assq 'kontinuum-wasted ts)) (jref wit "tsBaselineWasted"))
                       (cdr (assq 'zero-leak? sql))
                       (cdr (assq 'zero-leak? jsn))
                       (cdr (assq 'zero-leak? ts)))
                (begin
                  (displayln "[WITNESS-REJECTED] contract-decoder-dependent-funcs sql="
                             (cdr (assq 'kontinuum-wasted sql))
                             " json=" (cdr (assq 'kontinuum-wasted jsn))
                             " ts=" (cdr (assq 'kontinuum-wasted ts)))
                  (exit 1))
                (begin
                  (displayln "[WITNESS-UNREJECTED] contract-decoder-dependent-funcs")
                  (exit 0))))))))))

(register-witness-shard-dispatch!
  (lambda (prop wit exp act)
    (cond
      ((string=? prop "naive-spoof-and-packed-mtl-preserve-sparse-moe-working-set-bound")
       (replay-host-uma-weight-profile-naive-spoof-and-packed wit))
      ((string=? prop "naive-full-cold-read-and-zombie-cut-match-law-thirty-hydration")
       (replay-epistemic-merkle-range-naive-full-and-zombie wit))
      ((string=? prop "naive-unverified-slice-and-offset-splice-preserve-merkle-index-law")
       (replay-org-mrr-merkle-index-naive-tamper-and-splice wit))
      ((string=? prop "naive-prefix-split-and-misaligned-v4-preserve-neox-pair-closure")
       (replay-super-topm-topology-naive-prefix-and-v4 wit))
      ((string=? prop "naive-uma-overflow-and-unbounded-rollout-respect-keg3-budget-bound")
       (replay-eagle-keg3-naive-uma-and-rollout wit))
      ((string=? prop "naive-assistant-and-gaslight-turns-preserve-bitemporal-endorser-law")
       (replay-context-ledger-naive-assistant-and-gaslight wit))
      ((string=? prop "naive-unbounded-overflow-pruner-matches-circuit-breaker-convergence")
       (replay-exact-lmhead-pruner-naive-breaker wit))
      ((string=? prop "naive-cfg-full-retry-dominates-delimited-clause-rollback-waste")
       (replay-contract-decoder-dependent-funcs-naive-cfg-waste wit))
      (else
       (displayln "[WITNESS-UNKNOWN-PROPERTY-EXT6] " prop)
       (exit 0)))))
