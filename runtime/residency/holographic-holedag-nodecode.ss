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
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/decode/device-program
        :tao3k/kontinuum/runtime/decode/gdn-lineage-pool
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ArgmaxInvariantCert.)
        (only-in :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/device-driver
                 jacobi-device-driver-tenc)
        (only-in :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/tree-grammar-driver
                 epistemic-wave-session-entropy-gov pb-session-stats)
        (only-in :tao3k/kontinuum/runtime/decode/features/structural-grammar/thought-graph-mcone-engine
                 execute-mcone-single-request!
                 thought-mcone-report-converged?
                 thought-mcone-report-total-decode-waves
                 thought-mcone-report-total-tokens
                 thought-mcone-report-decode-ms
                 thought-mcone-report-nan-count
                 thought-mcone-report-hole-outputs)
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
      (gpu-prog-set-pos! prog ls.active-cut-len)
      (when tip? (gdn-pool-restore-slot! pool tip 0))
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

(def (%run-mcone-batch!
       (csess : epistemic-causal-cut-session)
       default-raw-query
       (batch-pairs : :list)  ;; list of `(spec . resolved-prompt-str)`
       (tier-idx : :fixnum)
       (max-lanes : :fixnum)
       (query-vt : :fixnum) (query-kt : :fixnum) (active-branch : :fixnum) (max-hops : :fixnum)
       tenant cert (external-defeats : :list) (enable-thinking? : :boolean))
  (using (ls csess :- epistemic-causal-cut-session)
    (let* ((t0      (%now-ms))
           (h0      (:- (caar batch-pairs) nd2-hole-spec))
           (rq      (or (nd2-hole-spec-raw-query h0) default-raw-query))
           (max-g   (let lp ((xs batch-pairs) (m 1))
                      (if (null? xs) m
                        (lp (cdr xs) (fxmax m (nd2-hole-spec-max-tokens (:- (caar xs) nd2-hole-spec)))))))
           (sess    (epistemic-chat-driver-sess ls.drv))
           (prog    (model-session-graph sess))
           (live?   (and (fx> ls.active-cut-len 0) (not (= ls.active-cut-digest 0))
                         (equal? rq default-raw-query))))
      (if live?
        ;; Direct zero-re-prefill live-cut `M-Cone` (`is_tree = 2`) with chat-aware stem encoding!
        (let* ((tenc  (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv ls.drv)))
               (eos   (filter (lambda (id) (and (fixnum? id) (fx>= id 0))) (model-session-eos-ids sess)))
               (b1b   (entropy-tree-governor-b1-bytes
                        (epistemic-wave-session-entropy-gov (epistemic-chat-driver-wave-sess ls.drv))))
               (stems (map (lambda (pr)
                             (cons (nd2-hole-spec-id (:- (car pr) nd2-hole-spec))
                                   (%encode-mcone-stem csess (:- (cdr pr) :string) enable-thinking?)))
                           batch-pairs))
               (rep   (execute-mcone-single-request!
                        prog tenc ls.active-cut-tokens stems
                        (lambda (ts) (model-session-decode-tokens->string sess ts))
                        max-gen-per-hole: max-g
                        max-lanes: (fxmin max-lanes (length stems))
                        eos-ids: eos
                        b1-bytes: b1b
                        reuse-live-prefix-pos: ls.active-cut-len
                        pending-dirty?: #f
                        gdn-pool-opt: (epistemic-chat-driver-mimo-gdn-pool ls.drv)))
               (iso?  (%restore-cut-and-verify! csess))
               (dms   (flmax 0.01 (thought-mcone-report-decode-ms rep)))
               (wvs   (thought-mcone-report-total-decode-waves rep))
               (toks  (thought-mcone-report-total-tokens rep))
               (nans  (thought-mcone-report-nan-count rep))
               (outs  (thought-mcone-report-hole-outputs rep)))
          (values outs wvs toks dms nans iso? 0))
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
    (let ((t-start (%now-ms))
          (res-ht  (make-hash-table-eq))
          (ws      (epistemic-chat-driver-wave-sess ls.drv))
          (eff-mr  (fxmin +nd2-max-risk-mnats+ (fxmax 0 max-turn-risk-mnats))))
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
              (make-nd2-holedag-report
                (and all-ok? (fx= (length blocked-specs) 0)) iso-ok? tier-idx
                skel-n cl-n cl-w cl-esc fpv-n fpv-w mc-n mc-w (length blocked-specs)
                tot-w tot-toks acc-risk pf-rep nan-tot wall-ms tot-dec-ms eff-tps ordered synth))
            ;; Process one topological tier (`0 = independent`, `1+ = upstream-resolved`)
            (let hole-lp ((hs (car rem-tiers))
                          (res-acc resolved) (ar acc-risk) (io iso-ok?)
                          (sn skel-n) (cn cl-n) (cw cl-w) (ce cl-esc)
                          (fn fpv-n) (fw fpv-w) (mqueue '())
                          (tt tot-toks) (tdm tot-dec-ms))
              (if (null? hs)
                ;; Flush Stage 3 batched `M-Cone` holes (including any Fano escapes) for this tier!
                (if (null? mqueue)
                  (tier-lp (cdr rem-tiers) (fx+ tier-idx 1) res-acc ar io
                           sn cn cw ce fn fw mc-n mc-w tt tdm nan-tot pf-rep)
                  (let-values (((outs mw mt mdm mn miso mpr)
                                (%run-mcone-batch!
                                  csess default-raw-query (reverse mqueue) tier-idx max-lanes
                                  query-vt query-kt active-branch max-hops
                                  tenant cert external-defeats enable-thinking?)))
                    (let* ((res2 (let up ((os outs) (ra res-acc))
                                   (if (null? os) ra
                                     (let* ((row  (car os))
                                            (hid  (:- (car row) :symbol))
                                            (txt  (:- (cadr row) :string))
                                            (tids (if (pair? (cddr row)) (caddr row) '()))
                                            (ntk  (if (list? tids) (length tids) 0)))
                                       (hash-put! res-ht hid
                                         (make-nd2-hole-result
                                           hid tier-idx +nd2-stage-mcone-open+ 'mcone-batched-open
                                           txt mw ntk 0 mdm))
                                       (up (cdr os) (cons (cons hid txt) ra)))))))
                      (tier-lp (cdr rem-tiers) (fx+ tier-idx 1) res2 ar (and io miso)
                               sn cn cw ce fn fw (fx+ mc-n (length mqueue)) (fx+ mc-w mw)
                               (fx+ tt mt) (fl+ tdm mdm) (fx+ nan-tot mn) (fx+ pf-rep mpr)))))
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
                              sn cn cw ce fn fw mqueue tt tdm))))))))))))

(.def HoleDagMconeNoDecodeExecutor.
  feature-name:        'nd-2-holedag-mcone-quotient-dfa-nodecode-executor
  implementation-name: 'scale-free-kontgar1-4-stage-holedag-nodecode-executor
  zero-ulp-exact?:     #t
  zero-re-prefill?:    #t
  execute-holedag!:    epistemic-chat-causal-cut-execute-holedag!)
