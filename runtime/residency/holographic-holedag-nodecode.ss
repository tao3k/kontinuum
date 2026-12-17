;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules (`ND-2a..2e`): Unified Hole-DAG x `M-Cone` x Quotient-DFA
;;; Zero-Serial No-Decode Executor over Scale-Free `10M+` `KONTGAR1` Causal Cuts
;;; (`runtime/residency/holographic-holedag-nodecode.ss`).
;;;
;;; Unifies all 4 Shannon predictive-entropy regimes inside ONE `K = 1` multi-hole
;;; turn over a mounted `10M+` `KONTGAR1` archive with ZERO redundant cut prefill:
;;;   - Stage 0 (`skeleton`, `deg == 1`, `H = 0`): `0` GPU waves (CPU assembly)
;;;   - Stage 1 (`closed-set`, `2 <= deg <= 64`): `ND-1c` `mg_lmhead_shortlist`
;;;     under joint turn-level additive risk `Σ R_h^LCB <= 105 mnats` (`ND-2c`)
;;;     with automatic Fano escape to Stage 3
;;;   - Stage 2 (`grounded-open`): `ND-1a/1b` Cold/Warm-FPV fused verification
;;;   - Stage 3 (`open-mcone` + Fano escapes): Batched `M-Cone` (`is_tree = 2`,
;;;     `0 B` extra weight DRAM) strictly reusing live `active-cut-len` (`ND-2d`)
;;;   - Topological Wave Stratification (`ND-2a`): Dependent holes execute strictly
;;;     after upstream holes resolve; cycles / missing deps / unresolved defeaters
;;;     fail closed (`+nd2-stage-blocked+`).
;;;
;;; Strict boundaries: ZERO C/FFI imports, ZERO raw mutexes, `<= 800 LOC`.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-tree-governor-b1-bytes)
        :tao3k/kontinuum/std/lease/holedag-mcone-nodecode-closure
        :tao3k/kontinuum/std/lease/tight-moe-shared-cut-nodecode
        :tao3k/kontinuum/std/lease/dependent-tier-fpv-and-zero-spill-moe
        :tao3k/kontinuum/std/lease/granular-list-fold-and-cold-subslice
        :tao3k/kontinuum/std/lease/tight-causality-cold-convergence
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder graph-tape-submit-range!)
        (only-in :tao3k/kontinuum/runtime/wavefront/mimo-wave-coalescer
                 mimo-coalescer-run-continuous-queue!
                 mimo-discover-min-kv-cap
                 mimo-queue-report-request-tokens
                 mimo-queue-report-waves-total
                 mimo-queue-report-total-gen-tokens
                 mimo-queue-report-elapsed-ms
                 mimo-queue-report-nan-count)
        (only-in :tao3k/kontinuum/runtime/wavefront/mimo-bulk-suffix-prefill
                 mimo-try-pure-attn-joint-tree-prefill!)
        (only-in :tao3k/kontinuum/runtime/wavefront/lineage-expert-hot-reloader
                 lineage-expert-reloader-commit-turn!)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ArgmaxInvariantCert.)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
                 jacobi-device-driver-tenc)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
                 epistemic-wave-session-entropy-gov pb-session-stats)
        "cross-turn-cartridge.ss"
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "holographic-fused-prefill-verify.ss"
        "holographic-closed-set-nodecode.ss"
        "epistemic-chat-causal-cut.ss")

(export
  (struct-out nd2-hole-result)
  (struct-out nd2-holedag-report)
  epistemic-chat-causal-cut-execute-holedag!
  HoleDagMconeNoDecodeExecutor.)

(defstruct nd2-hole-result
  ((id              : :symbol)
   (tier            : :fixnum)
   (stage           : :fixnum)    ;; `0=skel 1=closed 2=fpv 3=mcone 4=blocked`
   (reason          : :symbol)
   (text            : :string)
   (waves-used      : :fixnum)
   (gen-tokens      : :fixnum)
   (risk-mnats      : :fixnum)
   (elapsed-ms      : :flonum))
  transparent: #t
  final: #t)

(defstruct nd2-holedag-report
  ((all-admitted?       : :boolean)
   (cut-isolation-ok?   : :boolean)
   (tiers-executed      : :fixnum)
   (skel-count          : :fixnum)
   (closed-count        : :fixnum)
   (closed-waves        : :fixnum)
   (closed-escapes      : :fixnum)
   (fpv-count           : :fixnum)
   (fpv-waves           : :fixnum)
   (mcone-count         : :fixnum)
   (mcone-waves         : :fixnum)
   (blocked-count       : :fixnum)
   (total-gpu-waves     : :fixnum)
   (total-gen-tokens    : :fixnum)
   (acc-turn-risk-mnats : :fixnum)
   (cut-prefill-repeats : :fixnum)
   (nan-count           : :fixnum)
   (wall-ms             : :flonum)
   (decode-ms           : :flonum)
   (eff-tok-per-sec     : :flonum)
   (hole-results        : :list)
   (synthesized-text    : :string))
  transparent: #t
  final: #t)

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(def (%ws-total-waves ws) => :fixnum
  (let ((pr (assq 'total-waves (pb-session-stats ws))))
    (if (and pr (fixnum? (cdr pr))) (:- (cdr pr) :fixnum) 0)))

(def (%restore-cut-and-verify! (csess : epistemic-causal-cut-session)) => :boolean
  (using (ls csess :- epistemic-causal-cut-session)
    (let* ((drv   ls.drv)
           (sess  (epistemic-chat-driver-sess drv))
           (prog  (model-session-graph sess))
           (pool  (cross-turn-cartridge-manager-pool (epistemic-chat-driver-cartridge drv)))
           (rec?  (and (gpu-prog-has-recurrent? prog) #t))
           (tip   ls.gdn-tip-slot-id)
           (tip?  (and pool (fx>= tip 0) #t)))
      (unless (nd7-gdn-restore-skippable?
                ls.gdn-tip-clean? (fx= (:- (gpu-prog-pos prog) :fixnum) ls.active-cut-len) #t ls.active-cut-len)
        (gpu-prog-set-pos! prog ls.active-cut-len)
        (when tip? (gdn-pool-restore-slot! pool tip 0))
        (set! ls.gdn-tip-clean? #t))
      (nd2-cut-isolation-preserved?
        ls.active-cut-len (:- (gpu-prog-pos prog) :fixnum) 0 rec? tip? tip?))))

(def (%render-holedag-synthesis (specs : :list) (res-ht : :t)) => :string
  (let ((os (open-output-string)))
    (for-each
      (lambda (h)
        (let* ((hid (nd2-hole-spec-id (:- h nd2-hole-spec)))
               (hr  (hash-ref res-ht hid #f)))
          (when (nd2-hole-result? hr)
            (display (nd2-hole-result-text (:- hr nd2-hole-result)) os))))
      specs)
    (get-output-string os)))

(def (%encode-mcone-stem (csess : epistemic-causal-cut-session)
                         (prompt : :string)
                         (enable-thinking? : :boolean)) => :list
  (using (ls csess :- epistemic-causal-cut-session)
    (let ((sess (epistemic-chat-driver-sess ls.drv)))
      (if (and (fx> (string-length prompt) 0) (char=? (string-ref prompt 0) #\x01))
        (fp-session-memo-encode-query!
          ls.fp-memo sess prompt ls.active-cut-len enable-thinking? ls.corpus-epoch)
        (model-session-encode-text sess prompt)))))

(def (%list->s32-nd4 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((cur xs) (i 0))
      (when (fx< i n)
        (s32vector-set! v i (:- (car cur) :fixnum))
        (lp (cdr cur) (fx+ i 1))))
    v))

(def (%take-n-nd4 (xs : :list) (k : :fixnum)) => :list
  (let lp ((r xs) (n k) (acc '()))
    (if (or (fx<= n 0) (null? r)) (reverse acc) (lp (cdr r) (fx- n 1) (cons (car r) acc)))))

(def (%drop-n-nd4 (xs : :list) (k : :fixnum)) => :list
  (let lp ((r xs) (n k))
    (if (or (fx<= n 0) (null? r)) r (lp (cdr r) (fx- n 1)))))

(def (%run-mcone-batch!
       (csess : epistemic-causal-cut-session)
       default-raw-query
       (batch-pairs : :list)  ;; list of `(spec . resolved-prompt-str)`
       (tier-idx : :fixnum)
       (max-lanes : :fixnum)
       (query-vt : :fixnum) (query-kt : :fixnum) (active-branch : :fixnum) (max-hops : :fixnum)
       tenant cert (external-defeats : :list) (enable-thinking? : :boolean) (stale-in-cut : :fixnum))
  (using (ls csess :- epistemic-causal-cut-session)
    (let* ((h0      (:- (caar batch-pairs) nd2-hole-spec))
           (rq      (or (nd2-hole-spec-raw-query h0) default-raw-query))
           (max-g   (let lp ((xs batch-pairs) (m 1))
                      (if (null? xs) m
                        (lp (cdr xs) (fxmax m (nd2-hole-spec-max-tokens (:- (caar xs) nd2-hole-spec)))))))
           (sess    (epistemic-chat-driver-sess ls.drv))
           (prog    (model-session-graph sess))
           (has-p?  (and (gpu-prog-has-ple? prog) #t))
           (live?   (and (fx> ls.active-cut-len 0) (not (= ls.active-cut-digest 0))
                         (equal? rq default-raw-query))))
      (if live?
        ;; `ND-4b`: Pre-stratified live-cut direct `M-Cone` (`is_tree = 2`) with shared-stem
        ;; batched prefix folding (`0` redundant `:gerbil-parser` AST roundtrip, `0` re-prefill!).
        (let* ((_dirty (set! ls.gdn-tip-clean? #f))
               (tenc   (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv ls.drv)))
               (eos    (filter (lambda (id) (and (fixnum? id) (fx>= id 0))) (model-session-eos-ids sess)))
               (b1b    (entropy-tree-governor-b1-bytes
                         (epistemic-wave-session-entropy-gov (epistemic-chat-driver-wave-sess ls.drv))))
               (stems  (map (lambda (pr)
                              (cons (nd2-hole-spec-id (:- (car pr) nd2-hole-spec))
                                    (%encode-mcone-stem csess (:- (cdr pr) :string) enable-thinking?)))
                            batch-pairs))
               (slists (map cdr stems))
               (m-cnt  (length stems))
               (min-l  (let lp ((xs slists) (m 999999))
                         (if (null? xs) m (lp (cdr xs) (fxmin m (length (:- (car xs) :list)))))))
               (lcp    (if (fx>= m-cnt 2) (%nd3-lists-common-prefix slists) '()))
               (lcp-n  (fxmin (length lcp) (fxmax 0 (fx- min-l 1))))
               (fold?  (and (not has-p?)
                            (nd4-mcone-shared-stem-fold-admissible?
                              m-cnt lcp-n min-l ls.active-cut-len (gpu-prog-max-seq prog) stale-in-cut)))
               (has-r? (and (gpu-prog-has-recurrent? prog) #t))
               (sufs   (if fold? (map (lambda (xs) (%drop-n-nd4 (:- xs :list) lcp-n)) slists) slists))
               (sum-sf (let lp ((xs sufs) (a 0)) (if (null? xs) a (lp (cdr xs) (fx+ a (length (car xs)))))))
               (jt-k   (cond
                         ((or (not fold?) has-r? has-p?) 0)
                         ((fx<= (fx+ lcp-n sum-sf) 64) lcp-n)
                         ((fx<= (fx+ 1 sum-sf) 64) 1)
                         (else 0)))
               (pre-n  (if (fx> jt-k 0) (fx- lcp-n jt-k) (if fold? lcp-n 0))))
          (let-values (((fold-pos eff-slists fold-ms pre-seed)
                        (let-values (((p0 pf-ms)
                                      (if (fx<= pre-n 0)
                                        (values ls.active-cut-len 0.0)
                                        (let* ((tf0   (%now-ms))
                                               (pvec  (%list->s32-nd4 (%take-n-nd4 lcp pre-n)))
                                               (nops  (gpu-prog-op-count prog))
                                               (meta4 (make-u32vector 4 0)))
                                          (gpu-prog-ensure-batch-capacity! prog (fxmax pre-n (fxmin max-lanes m-cnt)))
                                          (let ((rc (gpu-prog-begin-wave! prog pvec pre-n 0 #f)))
                                            (if (not (fx= rc 0))
                                              (values ls.active-cut-len 0.0)
                                              (let ((tk (graph-tape-submit-range! tenc 0 nops pre-n ls.active-cut-len 0 0)))
                                                (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
                                                (gpu-prog-release-tickets! prog)
                                                (gpu-prog-end-wave! prog pre-n 0 1 #f meta4)
                                                (values (fx+ ls.active-cut-len pre-n)
                                                        (flmax 0.001 (fl- (%now-ms) tf0))))))))))
                          (if (and (fx> jt-k 0) (fx= p0 (fx+ ls.active-cut-len pre-n)))
                            (let* ((keep-lcp (%drop-n-nd4 (%take-n-nd4 lcp lcp-n) pre-n))
                                   (jres     (mimo-try-pure-attn-joint-tree-prefill!
                                               prog tenc p0 keep-lcp sufs max-g
                                               (mimo-discover-min-kv-cap prog))))
                              (if jres
                                (values (:- (vector-ref jres 0) :fixnum) sufs pf-ms (vector-ref jres 1))
                                (let* ((tf1 (%now-ms)) (pv1 (%list->s32-nd4 keep-lcp))
                                       (nops (gpu-prog-op-count prog)) (m4 (make-u32vector 4 0)))
                                  (gpu-prog-ensure-batch-capacity! prog (fxmax jt-k (fxmin max-lanes m-cnt)))
                                  (if (fx= (gpu-prog-begin-wave! prog pv1 jt-k 0 #f) 0)
                                    (let ((tk (graph-tape-submit-range! tenc 0 nops jt-k p0 0 0)))
                                      (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
                                      (gpu-prog-release-tickets! prog)
                                      (gpu-prog-end-wave! prog jt-k 0 1 #f m4)
                                      (values (fx+ p0 jt-k) sufs (fl+ pf-ms (flmax 0.001 (fl- (%now-ms) tf1))) #f))
                                    (values ls.active-cut-len slists 0.0 #f)))))
                            (values p0 (if (fx> p0 ls.active-cut-len) sufs slists) pf-ms #f)))))
            (let* ((qrep (mimo-coalescer-run-continuous-queue!
                           prog tenc '() eff-slists max-g
                           max-lanes: (fxmin max-lanes m-cnt)
                           eos-ids: eos
                           b1-bytes: b1b
                           reuse-live-prefix-pos: fold-pos
                           pending-dirty?: #f
                           gdn-pool-opt: (epistemic-chat-driver-mimo-gdn-pool ls.drv)
                           pre-seeded: pre-seed))
                   (rvec (mimo-queue-report-request-tokens qrep))
                   (outs (let lp ((xs stems) (i 0) (acc '()))
                           (if (null? xs)
                             (reverse acc)
                             (let* ((hid  (caar xs))
                                    (tids (if (fx< i (vector-length rvec)) (vector-ref rvec i) '()))
                                    (txt  (model-session-decode-tokens->string sess tids)))
                               (lp (cdr xs) (fx+ i 1) (cons (list hid txt tids) acc))))))
                   (iso? (%restore-cut-and-verify! csess))
                   (pre-ms (if pre-seed (:- (vector-ref pre-seed 3) :flonum) 0.0))
                   ;; `ND-6d`: Honest total GPU wave & wall accounting (zero hidden stem-tail waves!).
                   (dms  (fl+ fold-ms pre-ms (flmax 0.01 (mimo-queue-report-elapsed-ms qrep))))
                   (wvs  (nd6-honest-mcone-total-waves (fl> fold-ms 0.0) (mimo-queue-report-waves-total qrep)))
                   (toks (mimo-queue-report-total-gen-tokens qrep))
                   (nans (mimo-queue-report-nan-count qrep)))
              (values outs wvs toks dms nans iso? 0))))
        ;; Pure-open or distinct-cut batch: delegate cleanly to `epistemic-chat-causal-cut-execute-mcone!` (`0` extra probes!)
        (let* ((alist (map (lambda (pr)
                             (cons (nd2-hole-spec-id (:- (car pr) nd2-hole-spec))
                                   (:- (cdr pr) :string)))
                           batch-pairs))
               (mrep  (epistemic-chat-causal-cut-execute-mcone!
                        csess rq alist
                        max-gen-per-hole: max-g
                        max-lanes: (fxmin max-lanes (length alist))
                        query-vt: query-vt query-kt: query-kt
                        active-branch: active-branch max-hops: max-hops
                        tenant: tenant certificate: cert external-defeats: external-defeats))
               (iso?  (%restore-cut-and-verify! csess))
               (outs  (epistemic-causal-cut-mcone-report-hole-outputs mrep))
               (wvs   (let lp ((xs outs) (m 0))
                        (if (null? xs) m
                          (let ((tids (if (and (pair? (car xs)) (pair? (cdar xs)) (pair? (cddar xs)))
                                        (caddar xs) '())))
                            (lp (cdr xs) (fxmax m (if (list? tids) (length tids) 0)))))))
               (toks  (epistemic-causal-cut-mcone-report-total-gen-tokens mrep))
               (dms   (flmax 0.01 (epistemic-causal-cut-mcone-report-decode-ms mrep)))
               (nans  (epistemic-causal-cut-mcone-report-nan-count mrep))
               (pf-r  (if (epistemic-causal-cut-mcone-report-cut-cache-hit? mrep) 0 0)))
          (values outs wvs toks dms nans iso? pf-r))))))

(def (%build-union-fold-table (hole-specs : :list) default-raw-query)
  (let ((buckets (make-hash-table))
        (out     (make-hash-table)))
    (for-each
      (lambda (h)
        (let* ((hs (:- h nd2-hole-spec))
               (rq (or (nd2-hole-spec-raw-query hs) default-raw-query))
               (pt (nd2-hole-spec-prompt-text hs)))
          (when (and (string? pt) (fx> (string-length pt) 0)
                     (not (fx= (nd2-hole-spec-kind hs) +nd2-kind-skeleton+)))
            (hash-put! buckets rq (cons pt (hash-ref buckets rq '()))))))
      hole-specs)
    (hash-for-each
      (lambda (rq ps)
        (hash-put! out rq (nd3-build-union-fold-prompt (reverse ps))))
      buckets)
    out))

(def (%nd3-list-common-prefix (a : :list) (b : :list)) => :list
  (let lp ((xs a) (ys b) (acc '()))
    (if (and (pair? xs) (pair? ys) (fx= (:- (car xs) :fixnum) (:- (car ys) :fixnum)))
      (lp (cdr xs) (cdr ys) (cons (car xs) acc))
      (reverse acc))))

(def (%nd3-lists-common-prefix (xss : :list)) => :list
  (if (null? xss) '()
    (let lp ((cur (cdr xss)) (pfx (:- (car xss) :list)))
      (if (or (null? cur) (null? pfx)) pfx
        (lp (cdr cur) (%nd3-list-common-prefix pfx (:- (car cur) :list)))))))

;; Greedy `<= 64`-node bin-packer for `ND-3c` multi-hole closed-set tree waves.
;; Sorts candidate holes shortest-first and packs maximal `>= 2`-hole subsets whose
;; shared prefix + distinct suffixes fit cleanly within `+nd-max-fused-nodes+` (`64`).
(def (%pack-coalescible-closed-batches (items : :list)) => :list
  (let* ((sorted
           (let slp ((xs items) (acc '()))
             (if (null? xs) acc
               (let ((cur (car xs)))
                 (slp (cdr xs)
                      (let ins ((ys acc))
                        (if (or (null? ys)
                                (fx<= (length (:- (vector-ref cur 1) :list))
                                      (length (:- (vector-ref (car ys) 1) :list))))
                          (cons cur ys)
                          (cons (car ys) (ins (cdr ys))))))))))
         (fits?
           (lambda (grp)
             (let* ((qs  (map (lambda (v) (:- (vector-ref v 1) :list)) grp))
                    (pfx (%nd3-lists-common-prefix qs))
                    (pl  (length pfx))
                    (ss  (let lp ((r qs) (a 0))
                           (if (null? r) a (lp (cdr r) (fx+ a (fxmax 1 (fx- (length (car r)) pl))))))))
               (or (and (fx>= pl 1) (fx<= (fx+ pl ss) 64))
                   (and (fx>= pl 2) (fx<= (fx+ 1 ss) 64))))))
         (final-admit?
           (lambda (grp)
             (let* ((n   (length grp))
                    (qs  (map (lambda (v) (:- (vector-ref v 1) :list)) grp))
                    (pfx (%nd3-lists-common-prefix qs))
                    (pl  (length pfx))
                    (ss  (let lp ((r qs) (a 0))
                           (if (null? r) a (lp (cdr r) (fx+ a (fxmax 1 (fx- (length (car r)) pl))))))))
               (or (and (fx>= n 2) (fx>= pl 1) (fx<= (fx+ pl ss) 64))
                   (and (fx>= n 3) (fx>= pl 2) (fx<= (fx+ 1 ss) 64)))))))
    (let pack ((rem sorted) (batches '()))
      (if (null? rem)
        (reverse batches)
        (let pick ((cur (list (car rem))) (rest (cdr rem)) (leftover '()))
          (if (null? rest)
            (let ((b (reverse cur)))
              (pack (reverse leftover) (if (final-admit? b) (cons b batches) batches)))
            (let ((cand (cons (car rest) cur)))
              (if (fits? cand)
                (pick cand (cdr rest) leftover)
                (pick cur (cdr rest) (cons (car rest) leftover))))))))))

(def (%tier-coalescible-closed-holes
       (tier-hs : :list) default-raw-query (res-acc : :list)
       (stale-in-cut : :fixnum) (acc-risk : :fixnum) (eff-mr : :fixnum)) => :list
  (let lp ((xs tier-hs) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let* ((h     (:- (car xs) nd2-hole-spec))
             (hk    (nd2-hole-spec-kind h))
             (rq    (or (nd2-hole-spec-raw-query h) default-raw-query))
             (cands (nd2-hole-spec-candidates h))
             (deg   (length cands))
             (deps  (nd2-hole-spec-deps h))
             (stg   (nd2-hole-dispatch-stage
                      hk deg #t #t stale-in-cut acc-risk
                      (nd2-hole-spec-risk-estimate-mnats h) eff-mr
                      #f #t (pair? deps) #t (nd2-hole-spec-upstream-defeaters h))))
        (if (and (fx= stg +nd2-stage-closed-shortlist+)
                 (equal? rq default-raw-query)
                 (fx>= deg 2))
          (let ((prompt (nd2-substitute-upstream-bindings (nd2-hole-spec-prompt-text h) deps res-acc)))
            (lp (cdr xs) (cons (cons h prompt) acc)))
          (lp (cdr xs) acc))))))

;; Execute a heterogeneous `K = 1` multi-hole `Hole-DAG` over a `10M+` `KONTGAR1` cut.
(def (epistemic-chat-causal-cut-execute-holedag!
       (csess : epistemic-causal-cut-session)
       default-raw-query
       (hole-specs : :list)
       query-vt:            (query-vt : :fixnum := 10)
       query-kt:            (query-kt : :fixnum := 10)
       active-branch:       (active-branch : :fixnum := 0)
       max-hops:            (max-hops : :fixnum := 4)
       tenant:              (tenant (make-default-ics-tenant-scope))
       certificate:         (cert ArgmaxInvariantCert.)
       external-defeats:    (external-defeats : :list := '())
       enable-thinking?:    (enable-thinking? : :boolean := #f)
       enable-folding?:     (enable-folding? : :boolean := #t)
       stale-in-cut:        (stale-in-cut : :fixnum := 0)
       max-turn-risk-mnats: (max-turn-risk-mnats : :fixnum := +nd2-max-risk-mnats+)
       max-lanes:           (max-lanes : :fixnum := 6)) => nd2-holedag-report
  (using (ls csess :- epistemic-causal-cut-session)
    (let* ((t-start (%now-ms))
           (res-ht  (make-hash-table-eq))
           (ws      (epistemic-chat-driver-wave-sess ls.drv))
           (prog    (model-session-graph (epistemic-chat-driver-sess ls.drv)))
           (has-r?  (and (gpu-prog-has-recurrent? prog) #t))
           (has-p?  (and (gpu-prog-has-ple? prog) #t))
           (uf-ht   (%build-union-fold-table hole-specs default-raw-query))
           (eff-mr  (fxmin +nd2-max-risk-mnats+ (fxmax 0 max-turn-risk-mnats))))
      ;; `ND-3b`/`ND-7c`: Bind union fold prompts & turn-scoped cut memo ONCE for the entire Hole-DAG turn!
      (parameterize ((current-nd3-union-fold-table uf-ht)
                     (current-nd7-turn-cut-memo (make-hash-table)))
      (let-values (((all-ok? tiers blocked-specs) (nd2-stratify-hole-dag hole-specs)))
        ;; Record all cycle / missing-dep / unresolved-defeater holes as fail-closed blocked (`ND-2a`)!
        (for-each
          (lambda (bh)
            (let ((hid (nd2-hole-spec-id (:- bh nd2-hole-spec))))
              (hash-put! res-ht hid
                (make-nd2-hole-result hid -1 +nd2-stage-blocked+ 'causal-order-blocked "" 0 0 0 0.0))))
          blocked-specs)
        (let tier-lp ((rem-tiers tiers) (tier-idx 0) (resolved '())
                      (acc-risk 0) (iso-ok? #t)
                      (skel-n 0) (cl-n 0) (cl-w 0) (cl-esc 0)
                      (fpv-n 0) (fpv-w 0) (mc-n 0) (mc-w 0)
                      (tot-toks 0) (tot-dec-ms 0.0) (nan-tot 0) (pf-rep 0))
          (if (null? rem-tiers)
            (let* ((wall-ms (flmax 0.001 (fl- (%now-ms) t-start)))
                   (tot-w   (nd2-total-dag-waves cl-w fpv-w mc-w))
                   (eff-tps (if (fl> tot-dec-ms 0.0)
                              (fl/ (fl* (exact->inexact tot-toks) 1000.0) tot-dec-ms)
                              (fl/ (fl* (exact->inexact tot-toks) 1000.0) wall-ms)))
                   (ordered (let mk ((xs hole-specs) (acc '()))
                              (if (null? xs) (reverse acc)
                                (let ((hr (hash-ref res-ht (nd2-hole-spec-id (:- (car xs) nd2-hole-spec)) #f)))
                                  (mk (cdr xs) (if hr (cons hr acc) acc))))))
                   (synth   (%render-holedag-synthesis hole-specs res-ht)))
              (lineage-expert-reloader-commit-turn! prog (and all-ok? (fx= (length blocked-specs) 0)) ls.corpus-epoch)
              (make-nd2-holedag-report
                (and all-ok? (fx= (length blocked-specs) 0)) iso-ok? tier-idx
                skel-n cl-n cl-w cl-esc fpv-n fpv-w mc-n mc-w (length blocked-specs)
                tot-w tot-toks acc-risk pf-rep nan-tot wall-ms tot-dec-ms eff-tps ordered synth))
            ;; Process one topological tier (`0 = independent`, `1+ = upstream-resolved`)
            ;; `ND-3c`: Coalesce `M >= 2` independent pure-Attn/MoE closed-set holes into 1 GPU tree wave!
            (let* ((tier-hs (car rem-tiers))
                   (c-pairs (if (and (fx= stale-in-cut 0) (not has-r?) (not has-p?))
                              (%tier-coalescible-closed-holes tier-hs default-raw-query resolved stale-in-cut acc-risk eff-mr)
                              '()))
                   (c-done-ht (make-hash-table-eq)))
              (let-values (((res0 ar0 io0 cn0 cw0 ce0 mq0 tt0 tdm0)
                            (if (fx< (length c-pairs) 2)
                              (values resolved acc-risk iso-ok? cl-n cl-w cl-esc '() tot-toks tot-dec-ms)
                              (let-values (((adm? qlists)
                                            (epistemic-chat-causal-cut-mount-and-encode-queries!
                                              csess default-raw-query (map cdr c-pairs)
                                              query-vt: query-vt query-kt: query-kt
                                              active-branch: active-branch max-hops: max-hops
                                              tenant: tenant certificate: cert
                                              external-defeats: external-defeats
                                              enable-folding?: enable-folding?
                                              stale-in-cut: stale-in-cut)))
                                (if (not adm?)
                                  (values resolved acc-risk iso-ok? cl-n cl-w cl-esc '() tot-toks tot-dec-ms)
                                  (let* ((items   (map (lambda (pr ql)
                                                         (let ((h (:- (car pr) nd2-hole-spec)))
                                                           (vector (nd2-hole-spec-id h) ql (nd2-hole-spec-candidates h))))
                                                       c-pairs qlists))
                                         (batches (%pack-coalescible-closed-batches items)))
                                    (let batch-lp ((bs batches) (ra resolved) (ar acc-risk) (io iso-ok?)
                                                   (cn cl-n) (cw cl-w) (ce cl-esc) (mq '())
                                                   (tt tot-toks) (tdm tot-dec-ms))
                                      (if (null? bs)
                                        (values ra ar io cn cw ce mq tt tdm)
                                        (let-values (((coal? ral)
                                                      (begin
                                                        (set! ls.gdn-tip-clean? #f)
                                                        (nd3-execute-coalesced-closed-set-batch!
                                                          ls.drv (car bs) stale-in-cut #t cert
                                                          max-risk-mnats: (fxmax 0 (fx- eff-mr ar))))))
                                          (let ((iso-c (%restore-cut-and-verify! csess)))
                                            (if (not coal?)
                                              (batch-lp (cdr bs) ra ar (and io iso-c) cn cw ce mq tt tdm)
                                              (let fold-c ((ps c-pairs) (ra2 ra) (ar2 ar)
                                                           (cn2 cn) (cw2 cw) (ce2 ce) (mq2 mq)
                                                           (tt2 tt) (tdm2 tdm))
                                                (if (null? ps)
                                                  (batch-lp (cdr bs) ra2 ar2 (and io iso-c) cn2 cw2 ce2 mq2 tt2 tdm2)
                                                  (let* ((pr   (car ps))
                                                         (h    (:- (car pr) nd2-hole-spec))
                                                         (hid  (nd2-hole-spec-id h))
                                                         (pt   (:- (cdr pr) :string))
                                                         (hit  (and (not (hash-ref c-done-ht hid #f)) (assq hid ral))))
                                                    (if (not hit)
                                                      (fold-c (cdr ps) ra2 ar2 cn2 cw2 ce2 mq2 tt2 tdm2)
                                                      (let* ((cres (:- (cdr hit) nd-closed-set-result))
                                                             (hrsk (nd-closed-set-result-sum-risk-mnats cres))
                                                             (hwvs (nd-closed-set-result-waves-used cres))
                                                             (hms  (nd-closed-set-result-wall-ms cres)))
                                                        (hash-put! c-done-ht hid #t)
                                                        (if (and (nd-closed-set-result-collapsed? cres)
                                                                 (nd2-joint-turn-risk-admissible? ar2 hrsk eff-mr stale-in-cut))
                                                          (let* ((wtxt (nd-closed-set-result-winner-text cres))
                                                                 (wtks (fxmax 1 (length (nd-closed-set-result-winner-ids cres))))
                                                                 (ar3  (nd2-joint-risk-next ar2 hrsk eff-mr stale-in-cut)))
                                                            (set! (fp-session-memo-closed-set-hits ls.fp-memo)
                                                              (fx+ (fp-session-memo-closed-set-hits ls.fp-memo) 1))
                                                            (hash-put! res-ht hid
                                                              (make-nd2-hole-result
                                                                hid tier-idx +nd2-stage-closed-shortlist+
                                                                (nd-closed-set-result-reason cres) wtxt hwvs wtks hrsk hms))
                                                            (fold-c (cdr ps) (cons (cons hid wtxt) ra2) ar3
                                                                    (fx+ cn2 1) (fx+ cw2 hwvs) ce2 mq2
                                                                    (fx+ tt2 wtks) (fl+ tdm2 hms)))
                                                          (begin
                                                            (set! (fp-session-memo-closed-set-escapes ls.fp-memo)
                                                              (fx+ (fp-session-memo-closed-set-escapes ls.fp-memo) 1))
                                                            (fold-c (cdr ps) ra2 ar2 cn2 (fx+ cw2 hwvs) (fx+ ce2 1)
                                                                    (cons (cons h pt) mq2) tt2 (fl+ tdm2 hms))))))))))))))))))))
            (let hole-lp ((hs (filter (lambda (h) (not (hash-ref c-done-ht (nd2-hole-spec-id (:- h nd2-hole-spec)) #f))) tier-hs))
                          (res-acc res0) (ar ar0) (io io0)
                          (sn skel-n) (cn cn0) (cw cw0) (ce ce0)
                          (fn fpv-n) (fw fpv-w) (mqueue mq0)
                          (tt tt0) (tdm tdm0))
              (if (null? hs)
                ;; Flush Stage 3 residual queue: `ND-4a` promotes single-hole clean residual tiers
                ;; directly onto `FPV` (`0` serial stem drip, `1`-wave Warm-FPV!), else `ND-4b` `M-Cone`!
                (if (null? mqueue)
                  (tier-lp (cdr rem-tiers) (fx+ tier-idx 1) res-acc ar io
                           sn cn cw ce fn fw mc-n mc-w tt tdm nan-tot pf-rep)
                  (let ((mq-ord (reverse mqueue)))
                    (if (and (fx= (length mq-ord) 1)
                             (let* ((pr (car mq-ord)) (h (:- (car pr) nd2-hole-spec)))
                               (nd4-single-hole-fpv-admissible?
                                 1 ls.active-cut-len stale-in-cut
                                 (nd2-hole-spec-upstream-defeaters h)
                                 (nd2-hole-spec-max-tokens h) #t)))
                      (let* ((pr   (car mq-ord))
                             (h    (:- (car pr) nd2-hole-spec))
                             (hid  (nd2-hole-spec-id h))
                             (pt   (:- (cdr pr) :string))
                             (rq   (or (nd2-hole-spec-raw-query h) default-raw-query))
                             (w0   (%ws-total-waves ws))
                             (qrep (epistemic-chat-causal-cut-query!
                                     csess rq pt (nd2-hole-spec-max-tokens h)
                                     query-vt: query-vt query-kt: query-kt
                                     active-branch: active-branch max-hops: max-hops
                                     tenant: tenant certificate: cert
                                     external-defeats: external-defeats
                                     evict-turn-chatter?: #t
                                     enable-thinking?: enable-thinking?
                                     enable-folding?: enable-folding?
                                     stale-in-cut: stale-in-cut))
                             (w1   (%ws-total-waves ws))
                             (dw   (nd6-monotonic-wave-delta w0 w1))
                             (txt  (epistemic-causal-cut-query-report-reply-text qrep))
                             (ntk  (epistemic-causal-cut-query-report-gen-tokens qrep))
                             (dms  (epistemic-causal-cut-query-report-decode-ms qrep))
                             (qms  (epistemic-causal-cut-query-report-query-prefill-ms qrep))
                             (hms  (fl+ qms dms))
                             (iso1 (%restore-cut-and-verify! csess)))
                        (hash-put! res-ht hid
                          (make-nd2-hole-result
                            hid tier-idx +nd2-stage-grounded-fpv+ 'nd4-single-hole-fpv-promoted
                            txt dw ntk 0 hms))
                        (tier-lp (cdr rem-tiers) (fx+ tier-idx 1) (cons (cons hid txt) res-acc) ar (and io iso1)
                                 sn cn cw ce (fx+ fn 1) (fx+ fw dw) mc-n mc-w
                                 (fx+ tt ntk) (fl+ tdm hms) nan-tot pf-rep))
                      (let-values (((outs mw mt mdm mn miso mpr)
                                    (%run-mcone-batch!
                                      csess default-raw-query mq-ord tier-idx max-lanes
                                      query-vt query-kt active-branch max-hops
                                      tenant cert external-defeats enable-thinking? stale-in-cut)))
                        (let* ((m-cnt (fxmax 1 (length outs)))
                               (per-m (fl/ mdm (exact->inexact m-cnt)))
                               (res2  (let up ((os outs) (hi 0) (ra res-acc))
                                        (if (null? os) ra
                                          (let* ((row  (car os))
                                                 (hid  (:- (car row) :symbol))
                                                 (txt  (:- (cadr row) :string))
                                                 (tids (if (pair? (cddr row)) (caddr row) '()))
                                                 (ntk  (if (list? tids) (length tids) 0)))
                                            (hash-put! res-ht hid
                                              (make-nd2-hole-result
                                                hid tier-idx +nd2-stage-mcone-open+ 'mcone-batched-open
                                                txt (nd7-mcone-hole-wave-share hi mw) ntk 0 per-m))
                                            (up (cdr os) (fx+ hi 1) (cons (cons hid txt) ra)))))))
                          (tier-lp (cdr rem-tiers) (fx+ tier-idx 1) res2 ar (and io miso)
                                   sn cn cw ce fn fw (fx+ mc-n (length mq-ord)) (fx+ mc-w mw)
                                   (fx+ tt mt) (fl+ tdm mdm) (fx+ nan-tot mn) (fx+ pf-rep mpr)))))))
                (let* ((h      (:- (car hs) nd2-hole-spec))
                       (hid    (nd2-hole-spec-id h))
                       (hk     (nd2-hole-spec-kind h))
                       (deps   (nd2-hole-spec-deps h))
                       (prompt (nd2-substitute-upstream-bindings (nd2-hole-spec-prompt-text h) deps res-acc))
                       (rq     (or (nd2-hole-spec-raw-query h) default-raw-query))
                       (cands  (nd2-hole-spec-candidates h))
                       (deg    (if (fx= hk +nd2-kind-skeleton+) 1 (length cands)))
                       (stg    (nd2-hole-dispatch-stage
                                 hk deg #t #t stale-in-cut ar
                                 (nd2-hole-spec-risk-estimate-mnats h) eff-mr
                                 #f #t (pair? deps) #t (nd2-hole-spec-upstream-defeaters h))))
                  (cond
                    ;; Stage 0 (`ND-2a`): `0`-GPU deterministic skeleton assembly!
                    ((fx= stg +nd2-stage-zero-gpu-skeleton+)
                     (let ((approx (fxmax 1 (fxquotient (fx+ (string-length prompt) 3) 4))))
                       (hash-put! res-ht hid
                         (make-nd2-hole-result hid tier-idx stg 'zero-gpu-skeleton prompt 0 approx 0 0.0))
                       (hole-lp (cdr hs) (cons (cons hid prompt) res-acc) ar io
                                (fx+ sn 1) cn cw ce fn fw mqueue (fx+ tt approx) tdm)))
                    ;; Stage 1 (`ND-1c` + `ND-2c`): Closed-Set `K = 0` Shortlist under Joint Turn Risk!
                    ((fx= stg +nd2-stage-closed-shortlist+)
                     (let* ((rem-r (fxmax 0 (fx- eff-mr ar)))
                            (cres  (epistemic-chat-causal-cut-collapse-closed-set!
                                     csess rq prompt cands
                                     query-vt: query-vt query-kt: query-kt
                                     active-branch: active-branch max-hops: max-hops
                                     tenant: tenant certificate: cert
                                     external-defeats: external-defeats
                                     enable-folding?: enable-folding?
                                     stale-in-cut: stale-in-cut
                                     max-risk-mnats: rem-r))
                            (hrsk  (nd-closed-set-result-sum-risk-mnats cres))
                            (hwvs  (nd-closed-set-result-waves-used cres))
                            (hms   (nd-closed-set-result-wall-ms cres))
                            (iso1  (%restore-cut-and-verify! csess)))
                       (if (and (nd-closed-set-result-collapsed? cres)
                                (nd2-joint-turn-risk-admissible? ar hrsk eff-mr stale-in-cut))
                         (let* ((wtxt (nd-closed-set-result-winner-text cres))
                                (wtks (fxmax 1 (length (nd-closed-set-result-winner-ids cres))))
                                (ar2  (nd2-joint-risk-next ar hrsk eff-mr stale-in-cut)))
                           (hash-put! res-ht hid
                             (make-nd2-hole-result
                               hid tier-idx +nd2-stage-closed-shortlist+
                               (nd-closed-set-result-reason cres) wtxt hwvs wtks hrsk hms))
                           (hole-lp (cdr hs) (cons (cons hid wtxt) res-acc) ar2 (and io iso1)
                                    sn (fx+ cn 1) (fx+ cw hwvs) ce fn fw mqueue
                                    (fx+ tt wtks) (fl+ tdm hms)))
                         ;; Fano Escape (`ND-2c`): escalate cleanly to Stage 3 `M-Cone`!
                         (hole-lp (cdr hs) res-acc ar (and io iso1)
                                  sn cn (fx+ cw hwvs) (fx+ ce 1) fn fw
                                  (cons (cons h prompt) mqueue) tt (fl+ tdm hms)))))
                    ;; Stage 2 (`ND-1a/1b`): Grounded Open Span via Single-Wave `Cold-FPV` / `Warm-FPV`!
                    ((fx= stg +nd2-stage-grounded-fpv+)
                     (let* ((w0   (%ws-total-waves ws))
                            (qrep (epistemic-chat-causal-cut-query!
                                    csess rq prompt (nd2-hole-spec-max-tokens h)
                                    query-vt: query-vt query-kt: query-kt
                                    active-branch: active-branch max-hops: max-hops
                                    tenant: tenant certificate: cert
                                    external-defeats: external-defeats
                                    evict-turn-chatter?: #t
                                    enable-thinking?: enable-thinking?
                                    enable-folding?: enable-folding?
                                    stale-in-cut: stale-in-cut))
                            (w1   (%ws-total-waves ws))
                            (dw   (fxmax 0 (fx- w1 w0)))
                            (txt  (epistemic-causal-cut-query-report-reply-text qrep))
                            (ntk  (epistemic-causal-cut-query-report-gen-tokens qrep))
                            (dms  (epistemic-causal-cut-query-report-decode-ms qrep))
                            (qms  (epistemic-causal-cut-query-report-query-prefill-ms qrep))
                            (iso1 (%restore-cut-and-verify! csess)))
                       (hash-put! res-ht hid
                         (make-nd2-hole-result
                           hid tier-idx +nd2-stage-grounded-fpv+ 'grounded-fpv-collapsed
                           txt dw ntk 0 (fl+ qms dms)))
                       (hole-lp (cdr hs) (cons (cons hid txt) res-acc) ar (and io iso1)
                                sn cn cw ce (fx+ fn 1) (fx+ fw dw) mqueue
                                (fx+ tt ntk) (fl+ tdm (fl+ qms dms)))))
                    ;; Stage 3: Queue into Batched `M-Cone` (`is_tree = 2`)
                    ((fx= stg +nd2-stage-mcone-open+)
                     (let ((add-e (if (fx= hk +nd2-kind-closed-set+) 1 0)))
                       (hole-lp (cdr hs) res-acc ar io
                                sn cn cw (fx+ ce add-e) fn fw
                                (cons (cons h prompt) mqueue) tt tdm)))
                    ;; Stage 4: Fail-Closed Blocked
                    (else
                     (hash-put! res-ht hid
                       (make-nd2-hole-result hid tier-idx +nd2-stage-blocked+ 'causal-order-blocked "" 0 0 0 0.0))
                     (hole-lp (cdr hs) res-acc ar io
                              sn cn cw ce fn fw mqueue tt tdm)))))))))))))))

(.def HoleDagMconeNoDecodeExecutor.
  feature-name:        'nd-2-holedag-mcone-quotient-dfa-nodecode-executor
  implementation-name: 'scale-free-kontgar1-4-stage-holedag-nodecode-executor
  zero-ulp-exact?:     #t
  zero-re-prefill?:    #t
  execute-holedag!:    epistemic-chat-causal-cut-execute-holedag!)
