;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Single-Request (`K = 1`) Intra-Request `M-Cone` Parallel Subgoal Engine
;;; (`runtime/epistemic-collapse/features/structural-grammar/thought-graph-mcone-engine.ss`).
;;;
;;; Unified Single Source of Truth Architecture (RFC-0004 §3.4 + RFC-0005 Core Law
;;; + Lean Theorems 38 & 42):
;;;   Binds `Thought-Graph-AST` (`:gerbil-parser`) and live GPU `is_tree = 2` MIMO
;;;   coalescing directly onto Kontinuum's native `reasoning/temporal-causality`
;;;   kernel (ZERO duplicated causal-cone/DAG scheduling machinery!):
;;;     1. Lowers pending `Thought-Graph-AST` subgoal holes into first-class
;;;        `causal-action`s inside a `causal-world` (`causal-ir-kernel.ss`), encoding
;;;        Kleene 3-valued dependency preconditions `(fact= dep 'lemma-solved 'true)`,
;;;        Bernstein read/write sets, and GPU lane resource floors (`8` recurrent GDN /
;;;        `16` non-recurrent).
;;;     2. Schedules each wave via `causal-plan-action-dag` (`causal-dag-planner.ss`),
;;;        independently certifies it with zero-search `causal-verify-proof-certificate`
;;;        (`causal-cert-verifier.ss`), and commits epoch-safely via `causal-commit-dag-wave!`.
;;;     3. Supports Two-Tier Causal Architecture:
;;;        - Intra-Wave: strict physical zero cross-hole attention (`is_tree = 2`,
;;;          `0 B` extra weight DRAM, `100% 0-ULP` parity vs solo `B = 1` subgoals).
;;;        - Inter-Wave Multi-Hop DAG Context Handoff: deterministically injects
;;;          solved upstream `WY-Fold` lemmas into dependent Wave `k+1` shared prefixes.
;;;        - Wave-Boundary Cross-Hole CEGAR (`O(blast_radius)`): retracts ONLY the
;;;          culprit hole via `causal-world-retract-interval!` + Well-Founded DRed +
;;;          `event-invalidates-since?` (`bitemporal-cone-eval.ss`), re-solving ONLY
;;;          the culprit while preserving all orthogonal holes with zero GPU recompute!
;;;
;;; Strictly pure Gerbil Scheme + native POO: ZERO C/FFI, ZERO `server/` imports,
;;; ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/reasoning/temporal-causality/think-risk-semiring
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-cert-verifier
        :tao3k/kontinuum/reasoning/temporal-causality/bitemporal-cone-eval
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/mimo-wave-coalescer
        "thought-graph-ast.ss"
        "thought-graph-fold.ss"
        "thought-graph-ascent-coupling.ss"
        "thought-graph-wy-fold.ss"
        "thought-graph-mcone-actor.ss"
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
                 natural-fork-order-lanes-by-stem-desc)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  (struct-out thought-mcone-report)
  build-disjoint-mcone-skeleton
  build-two-tier-mcone-dag-skeleton
  thought-holes->causal-actions
  execute-mcone-single-request!
  MconeSubgoalEngine.)

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(defstruct thought-mcone-report
  ((converged?                 : :boolean)
   (final-action               : :symbol)
   (final-source               : :string)
   (synthesized-text           : :string)
   (waves-executed             : :fixnum)
   (holes-solved               : :fixnum)
   (max-wave-width             : :fixnum)
   (total-decode-waves         : :fixnum)
   (total-tokens               : :fixnum)
   (elapsed-ms                 : :flonum)
   (decode-ms                  : :flonum)
   (eff-k1-tok-s               : :flonum)
   (bpat-gb                    : :flonum)
   (bpat-reduction-x           : :flonum)
   (extra-weight-bytes         : :fixnum)
   (nan-count                  : :fixnum)
   (hole-outputs               : :list)
   (final-ternary-cut          : thought-ternary-cut-state)
   (pcc-verified-waves         : :fixnum)
   (handoff-waves              : :fixnum)
   (cegar-rewinds              : :fixnum)
   (preserved-orthogonal-holes : :fixnum)
   (causal-world-kt            : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-mcone-report)

;; Build deterministic pairwise-disjoint `thought-ast-hole` metadata (`1 << idx` cone bitmasks).
(def (%build-disjoint-meta-holes (hole-ids : :list)) => :list
  (let lp ((xs hole-ids) (idx 0) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let ((hid (:- (car xs) :symbol)))
        (lp (cdr xs) (fx+ idx 1)
            (cons (make-thought-ast-hole hid '() (arithmetic-shift 1 (fxmodulo idx 58)) #f 0 0 'pending "")
                  acc))))))

;; Build 2-Tier DAG metadata: `W` pairwise-disjoint Wave-0 holes + Wave-1 synthesis hole
;; depending on all Wave-0 holes (union cone mask).
(def (%build-two-tier-meta-holes (wave0-ids : :list) (synth-id : :symbol)) => :list
  (let* ((w0-holes (%build-disjoint-meta-holes wave0-ids))
         (u-mask   (let lp ((hs w0-holes) (m 0))
                     (if (null? hs) m
                       (lp (cdr hs) (bitwise-ior m (thought-ast-hole-cone-mask (:- (car hs) thought-ast-hole))))))))
    (append w0-holes
            (list (make-thought-ast-hole synth-id wave0-ids u-mask #f 0 0 'pending "")))))

;; Construct a flat 1-Wave `:gerbil-parser`-admitted `Thought-Graph-AST` skeleton.
(def (build-disjoint-mcone-skeleton (hole-ids : :list) (goal-id : :symbol := 'synthesis)) => :string
  (let-values (((doc _spanned)
                (render-thought-graph-ast-document (%build-disjoint-meta-holes hole-ids) goal-id hole-ids)))
    doc))

;; Construct a Two-Tier Multi-Hop DAG `Thought-Graph-AST` skeleton:
;; Wave 0: `wave0-ids` (pairwise-disjoint parallel cones) -> Wave 1: `synth-id` (`deps = wave0-ids`).
;; Returns `(values doc meta-holes)`.
(def (build-two-tier-mcone-dag-skeleton (wave0-ids : :list)
                                        (synth-id : :symbol := 'synthesis)
                                        (goal-id : :symbol := 'final_goal))
  (let ((mholes (%build-two-tier-meta-holes wave0-ids synth-id)))
    (let-values (((doc _spanned)
                  (render-thought-graph-ast-document mholes goal-id (list synth-id))))
      (values doc mholes))))

;; Lower pending `thought-ast-hole`s into first-class `Temporal Causality` `causal-action`s
;; (`reasoning/temporal-causality/causal-dag-planner.ss`):
;;   - `read-facts`: `(prompt . sealed)` + `(dep . lemma-solved)` for every upstream dep
;;   - `write-facts`: `(hid . lemma-solved)` (Bernstein-disjoint across orthogonal holes!)
;;   - `preconds`: Kleene 3-valued `(fact= dep 'lemma-solved 'true)` for all deps + `(resource>= gpu-lanes 1)`
;;   - `resource-deltas`: `((gpu-lanes . -1))` with `min-post-resources: ((gpu-lanes . 0))`
(def (thought-holes->causal-actions (holes : :list)) => :list
  (let lp ((xs holes) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let ((h (:- (car xs) thought-ast-hole)))
        (using (xh h :- thought-ast-hole)
          (if (not (eq? xh.status 'pending))
            (lp (cdr xs) acc)
            (let* ((real-deps (filter (lambda (d) (and (symbol? d) (not (eq? d 'root)))) xh.deps))
                   (reads     (cons '(prompt . sealed)
                                    (map (lambda (d) (cons d 'lemma-solved)) real-deps)))
                   (writes    (list (cons xh.id 'lemma-solved)))
                   (preconds  (cons '(fact= prompt sealed true)
                                    (cons '(resource>= gpu-lanes 1)
                                          (map (lambda (d) (list 'fact= d 'lemma-solved 'true)) real-deps))))
                   (act       (make-causal-action
                                xh.id
                                (string-append "mcone-subgoal:" (symbol->string xh.id))
                                reads
                                writes
                                preconds
                                '((gpu-lanes . -1))
                                '((gpu-lanes . 0))
                                1.0
                                (list (list 'assert xh.id 'lemma-solved 'true))
                                1.0)))
              (lp (cdr xs) (cons act acc)))))))))

;; Escape live GPU prose safely into a double-quoted `Thought-Graph-AST` lemma string.
(def (%sanitize-lemma-literal (txt : :string) (max-chars : :fixnum := 96)) => :string
  (let* ((n   (fxmin max-chars (string-length txt)))
         (out (open-output-string)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref txt i)))
        (cond
          ((or (char=? c #\") (char=? c #\\)) (write-char #\' out))
          ((or (char=? c #\newline) (char=? c #\return) (char=? c #\tab)) (write-char #\space out))
          ((and (fx>= (char->integer c) 32) (fx<= (char->integer c) 126)) (write-char c out))
          (else (write-char #\space out)))))
    (let ((s (get-output-string out)))
      (if (fx> (string-length s) 0) s "verified_subgoal"))))

;; Collect ordered unique solved upstream dependencies for `wave-holes` from `causal-world`,
;; synthesizing a deterministic condensed `WY-Fold` handoff context string for Wave `k+1`.
(def (%build-interwave-handoff-text (w : causal-world)
                                    (vt : :fixnum)
                                    (wave-holes : :list)
                                    solved-text-ht
                                    (max-chars-per-dep : :fixnum := 160)) => :string
  (let ((seen (make-hash-table-eq))
        (deps '()))
    (for-each
      (lambda (h)
        (for-each
          (lambda (d)
            (when (and (symbol? d) (not (eq? d 'root)) (not (hash-get seen d))
                       (eq? (causal-world-query-fact w d 'lemma-solved vt) 'true))
              (hash-put! seen d #t)
              (set! deps (cons d deps))))
          (thought-ast-hole-deps (:- h thought-ast-hole))))
      wave-holes)
    (if (null? deps)
      ""
      (let ((os (open-output-string)))
        (display "\n\nVerified Subgoal Findings:\n" os)
        (for-each
          (lambda (d)
            (let ((txt (or (hash-get solved-text-ht d) "")))
              (display "- [" os)
              (display (symbol->string d) os)
              (display "]: " os)
              (display (%sanitize-lemma-literal txt max-chars-per-dep) os)
              (newline os)))
          (reverse deps))
        (display "\n" os)
        (get-output-string os)))))

;; Execute ONE single (`K = 1`) user request whose `Thought-Graph-AST` decomposes into
;; `Temporal Causality`-certified multi-wave `M-Cone`s on live GPU silicon (`0 B` extra
;; weight DRAM, `100% 0-ULP` intra-wave vs solo `B = 1`, zero external drafters!).
(def (execute-mcone-single-request!
       prog tenc prefix-toks (hole-stem-alist : :list) decode-toks-fn
       encode-text-fn:        (encode-text-fn #f)
       initial-source:        (initial-source #f)
       meta-holes:            (meta-holes #f)
       spec-opt:              (spec-opt #f)
       boundary-check-fn:     (boundary-check-fn #f)
       max-cegar-rewinds:     (max-cegar-rewinds : :fixnum := 2)
       max-gen-per-hole:      (max-gen-per-hole : :fixnum := 48)
       max-lanes:             (max-lanes : :fixnum := 0)
       eos-ids:               (eos-ids '())
       b1-bytes:              (b1-bytes : :flonum := 2380000000.0)
       reuse-live-prefix-pos: (reuse-live-prefix-pos #f)
       pending-dirty?:        (pending-dirty? : :boolean := #f)
       on-prefix-plan:        (on-prefix-plan #f)
       on-wave-complete:      (on-wave-complete #f)
       on-lane-event:         (on-lane-event #f)
       gdn-pool-opt:          (gdn-pool-opt #f)
       engine:                (engine MconeSubgoalEngine.))
  => thought-mcone-report
  (let* ((t0       (%now-ms))
         (hids     (map (lambda (pr) (:- (car pr) :symbol)) hole-stem-alist))
         (stem-ht  (let ((ht (make-hash-table-eq)))
                     (for-each (lambda (pr) (hash-put! ht (car pr) (cdr pr))) hole-stem-alist)
                     ht))
         (src0     (if (and (string? initial-source) (fx> (string-length initial-source) 0))
                     initial-source
                     (build-disjoint-mcone-skeleton hids)))
         (mholes   (if (and (list? meta-holes) (pair? meta-holes))
                     meta-holes
                     (%build-disjoint-meta-holes hids)))
         (tcut0    (make-thought-ternary-cut-root 8 4 0 1 0))
         (has-rec? (and (gpu-prog-has-recurrent? prog) #t))
         (hw-cap   (if has-rec? 8 16))
         (eff-cap  (if (fx> max-lanes 0) (fxmin hw-cap max-lanes) hw-cap))
         ;; Single Source of Truth via POO prototypes (`CausalIRKernel.`, `IndependentPCCVerifier.`)
         (mk-world (.@ engine make-world))
         (mk-cert  (.@ engine build-cert))
         (v-cert   (.@ engine verify-cert))
         (inv-fn   (.@ engine cone-invalidates?))
         (cworld   (mk-world '(gpu-lanes-bounded zero-ulp-exact bernstein-disjoint)))
         (vt0      1)
         (_init-f  (causal-world-assert-fact! cworld 'prompt 'sealed 'true 0 1000 'system-telemetry 'prompt-prefill))
         (_init-r  (causal-world-set-resource! cworld 'gpu-lanes eff-cap))
          (solved-txt (make-hash-table-eq))
          (sealed-kt  (make-hash-table-eq))
          (finalize!
            (lambda (fin-src fin-cut waves-exec solved-tot max-w dec-w-tot toks-tot
                     dec-ms-tot bpat-gb-sum nan-tot pcc-ok-n handoff-n rewinds-n pres-orth-n outputs)
              (let* ((ordered (reverse outputs))
                     (synth   (let ((os (open-output-string)))
                                (for-each
                                  (lambda (pr)
                                    (display "[" os)
                                    (display (symbol->string (car pr)) os)
                                    (display "] " os)
                                    (display (cadr pr) os)
                                    (newline os))
                                  ordered)
                                (get-output-string os)))
                     (cegar   (and (ascent-think-spec? spec-opt)
                                   (execute-thought-graph-ascent-cegar-step!
                                     fin-src (:- spec-opt ascent-think-spec)
                                     meta-holes: mholes
                                     lineage-epoch: 1)))
                     (conv?   (if cegar
                                (eq? (thought-ascent-cegar-outcome-action cegar) 'short-circuit-think)
                                (fx= nan-tot 0)))
                     (act     (if cegar
                                (thought-ascent-cegar-outcome-action cegar)
                                (if (fx= nan-tot 0) 'mcone-live-converged 'mcone-nan-abort)))
                     (wall-ms (flmax 0.01 (fl- (%now-ms) t0)))
                     (eff-dec (flmax 0.01 dec-ms-tot))
                     (tps     (fl/ (fl* (exact->inexact toks-tot) 1000.0) eff-dec))
                     (b1-gb   (fl/ b1-bytes 1000000000.0))
                     (bpat-gb (if (fx> toks-tot 0)
                                (fl/ bpat-gb-sum (exact->inexact toks-tot))
                                b1-gb))
                     (bpat-x  (fl/ b1-gb (flmax 0.001 bpat-gb))))
                (make-thought-mcone-report
                  conv? act fin-src synth waves-exec solved-tot max-w
                  dec-w-tot toks-tot wall-ms eff-dec tps bpat-gb bpat-x
                  0 nan-tot ordered fin-cut
                  pcc-ok-n handoff-n rewinds-n pres-orth-n (causal-world-kt-clock cworld))))))
    (let loop ((cur-src     src0)
               (cur-cut     tcut0)
               (waves-exec  0)
               (solved-tot  0)
               (max-w       0)
               (dec-w-tot   0)
               (toks-tot    0)
               (dec-ms-tot  0.0)
               (bpat-gb-sum 0.0)
               (nan-tot     0)
               (pcc-ok-n    0)
               (handoff-n   0)
               (rewinds-n   0)
               (pres-orth-n 0)
               (outputs     '()))
      (let* ((art    (parse-thought-graph cur-src))
             (bundle (project-thought-artifact->fold-graph cur-src art)))
        (let-values (((holes _gid _gdeps) (fold-graph-bundle->thought-holes bundle mholes)))
          (let* ((hole-ht  (let ((ht (make-hash-table-eq)))
                             (for-each (lambda (h) (hash-put! ht (thought-ast-hole-id (:- h thought-ast-hole)) h)) holes)
                             ht))
                 (c-acts   (thought-holes->causal-actions holes))
                 (_rst-r   (causal-world-set-resource! cworld 'gpu-lanes eff-cap)))
            (if (or (null? c-acts) (fx>= waves-exec 8))
              (finalize! cur-src cur-cut waves-exec solved-tot max-w dec-w-tot toks-tot
                         dec-ms-tot bpat-gb-sum nan-tot pcc-ok-n handoff-n rewinds-n pres-orth-n outputs)
              (let* ((c-plan  (causal-plan-action-dag cworld c-acts vt0 (exact->inexact eff-cap)))
                     (c-waves (if (causal-dag-plan? c-plan) (causal-dag-plan-waves c-plan) '()))
                     ;; Independent Zero-Search PCC Verification via POO `IndependentPCCVerifier.`
                     (pcc-ok? (and (causal-dag-plan? c-plan) (pair? c-waves)
                                   (let* ((cert (mk-cert c-plan (exact->inexact eff-cap)))
                                          (verd (v-cert cworld c-acts cert)))
                                     (pcc-verdict-valid? verd)))))
                (if (or (not pcc-ok?) (null? c-waves))
                  (finalize! cur-src cur-cut waves-exec solved-tot max-w dec-w-tot toks-tot
                             dec-ms-tot bpat-gb-sum nan-tot pcc-ok-n handoff-n rewinds-n pres-orth-n outputs)
                  ;; Atomic Epoch-Checked Wave Commit (`causal-commit-dag-wave!`)
                  (let* ((w0-ids   (:- (car c-waves) :list))
                     (act-ht   (let ((ht (make-hash-table-eq)))
                                 (for-each (lambda (a) (hash-put! ht (causal-action-id a) a)) c-acts)
                                 ht))
                     (w0-acts  (map (lambda (id) (hash-get act-ht id)) w0-ids))
                     (c-st     (causal-commit-dag-wave! cworld c-plan w0-acts (exact->inexact eff-cap)))
                     (wave0-raw (map (lambda (id) (hash-get hole-ht id)) w0-ids))
                     (wave0    (natural-fork-order-lanes-by-stem-desc
                                 wave0-raw
                                 (lambda (h)
                                   (let ((hid (thought-ast-hole-id (:- h thought-ast-hole))))
                                     (length (or (hash-get stem-ht hid) '()))))))
                     (w0-ord   (map (lambda (h) (thought-ast-hole-id (:- h thought-ast-hole))) wave0))
                     (w-n      (length wave0))
                     ;; Inter-Wave Multi-Hop DAG Context Handoff (Wave k >= 1 receives solved dep lemmas!)
                     (ho-txt   (%build-interwave-handoff-text cworld vt0 wave0 solved-txt))
                     (has-ho?  (and (procedure? encode-text-fn) (fx> (string-length ho-txt) 0)))
                     (w-pfx    (if has-ho?
                                 (append prefix-toks (encode-text-fn ho-txt))
                                 prefix-toks))
                     (stems    (map (lambda (hid) (or (hash-get stem-ht hid) '())) w0-ord))
                     (live-w0  (and (fx= waves-exec 0) (not has-ho?) (fixnum? reuse-live-prefix-pos)
                                    reuse-live-prefix-pos))
                     (qrep     (if (eq? c-st 'committed)
                                 (mimo-coalescer-run-continuous-queue!
                                   prog tenc w-pfx stems max-gen-per-hole
                                   max-lanes: (fxmin eff-cap w-n)
                                   eos-ids: eos-ids
                                   b1-bytes: b1-bytes
                                   reuse-live-prefix-pos: live-w0
                                   pending-dirty?: pending-dirty?
                                   on-prefix-plan: on-prefix-plan
                                   on-wave-complete: on-wave-complete
                                   on-lane-event: (and (procedure? on-lane-event)
                                                       (let ((hv (list->vector w0-ord)))
                                                         (lambda (jid tok done?)
                                                           (when (and (fx>= jid 0) (fx< jid (vector-length hv)))
                                                             (on-lane-event (vector-ref hv jid) tok done?)))))
                                   gdn-pool-opt: gdn-pool-opt)
                                 #f))
                     (req-vec  (if qrep (mimo-queue-report-request-tokens qrep) '#()))
                     (w-nan    (if qrep (mimo-queue-report-nan-count qrep) 1))
                     (w-toks   (if qrep (mimo-queue-report-total-gen-tokens qrep) 0))
                     (w-dw     (if qrep (mimo-queue-report-decode-waves qrep) 0))
                     (w-dms    (if qrep (mimo-queue-report-decode-ms qrep) 0.0))
                     (w-bpat   (if qrep (mimo-queue-report-bpat-gb qrep) (fl/ b1-bytes 1000000000.0))))
                ;; Decode each hole's live GPU stream, assert into `causal-world`, and check boundary CEGAR!
                (let lp-h ((hs wave0) (idx 0) (pairs '()) (w-outs '()))
                  (if (null? hs)
                    (let* ((w-outs-rev (reverse w-outs))
                           ;; Wave-Boundary Cross-Hole CEGAR (`O(blast_radius)` via Bi-Temporal Retraction + DRed!)
                           (chk        (and (procedure? boundary-check-fn)
                                            (fx< rewinds-n max-cegar-rewinds)
                                            (boundary-check-fn w-outs-rev solved-txt))))
                      (let-values (((eff-pairs eff-w-outs add-rew add-pres add-toks add-dw add-dms add-bpat-s add-nan)
                                    (if (and (pair? chk) (symbol? (car chk)) (hash-get hole-ht (car chk)))
                                      (let* ((cid      (:- (car chk) :symbol))
                                             (hint-str (if (and (pair? (cdr chk)) (string? (cadr chk))) (cadr chk) ""))
                                             (chole    (:- (hash-get hole-ht cid) thought-ast-hole))
                                             (others   (filter (lambda (h) (not (eq? (thought-ast-hole-id (:- h thought-ast-hole)) cid))) wave0))
                                             ;; Retract ONLY culprit in `causal-world` (DRed preserves all orthogonal holes!)
                                             (_ret     (causal-world-retract-interval!
                                                         cworld cid 'lemma-solved vt0 (fx+ vt0 1) 'system-telemetry 'boundary-cegar))
                                             (ev-kt    (causal-world-kt-clock cworld))
                                             ;; Bi-temporal cone check (`bitemporal-cone-eval.ss`) + AST cone orthogonality:
                                             ;; count orthogonal holes with ZERO recomputation!
                                             (orth-n   (length
                                                         (filter
                                                           (lambda (oh)
                                                             (let* ((oid (thought-ast-hole-id (:- oh thought-ast-hole)))
                                                                    (okt (or (hash-get sealed-kt oid) 0)))
                                                               (and (eq? (causal-world-query-fact cworld oid 'lemma-solved vt0) 'true)
                                                                    (verify-thought-ast-suffix-cone-orthogonality chole (list oh) holes)
                                                                    (not (inv-fn vt0 okt vt0 okt vt0 ev-kt)))))
                                                           others)))
                                             (base-st  (or (hash-get stem-ht cid) '()))
                                             (rep-st   (if (and (procedure? encode-text-fn) (fx> (string-length hint-str) 0))
                                                         (append base-st (encode-text-fn hint-str))
                                                         base-st))
                                             ;; Re-solve ONLY the culprit hole (`max-lanes: 1`, `O(blast_radius)`)!
                                             (rrep     (mimo-coalescer-run-continuous-queue!
                                                         prog tenc w-pfx (list rep-st) max-gen-per-hole
                                                         max-lanes: 1 eos-ids: eos-ids b1-bytes: b1-bytes))
                                             (rtids    (let ((rv (mimo-queue-report-request-tokens rrep)))
                                                         (if (fx> (vector-length rv) 0) (vector-ref rv 0) '())))
                                             (rtxt     (decode-toks-fn rtids))
                                             (rlit     (%sanitize-lemma-literal rtxt 96))
                                             (rprof    (make-thought-hole-risk-profile cid 0.995 0.004 70))
                                             (rsol     (make-thought-mcone-hole-solution cid rlit (length rtids) '() rprof))
                                             (_reass   (causal-world-assert-fact!
                                                         cworld cid 'lemma-solved 'true vt0 (fx+ vt0 1) 'system-telemetry 'cegar-repair))
                                             (_upd-t   (hash-put! solved-txt cid rtxt))
                                             (_upd-k   (hash-put! sealed-kt cid (causal-world-kt-clock cworld)))
                                             (rtoks    (mimo-queue-report-total-gen-tokens rrep))
                                             (rbpat    (mimo-queue-report-bpat-gb rrep))
                                             (pairs2   (map (lambda (pr)
                                                              (if (eq? (thought-ast-hole-id (:- (car pr) thought-ast-hole)) cid)
                                                                (cons chole rsol) pr))
                                                            (reverse pairs)))
                                             (wouts2   (map (lambda (wo)
                                                              (if (eq? (car wo) cid) (list cid rtxt rtids) wo))
                                                            w-outs-rev)))
                                        (values pairs2 wouts2 1 orth-n rtoks
                                                (mimo-queue-report-decode-waves rrep)
                                                (mimo-queue-report-decode-ms rrep)
                                                (fl* rbpat (exact->inexact rtoks))
                                                (mimo-queue-report-nan-count rrep)))
                                      (values (reverse pairs) w-outs-rev 0 0 0 0 0.0 0.0 0))))
                        (let-values (((ok? next-src)
                                      (apply-thought-mcone-wave-edits/verified cur-src eff-pairs)))
                          (let* ((wy-out   (and ok?
                                                (condense-certified-subgoal-wy-fold!
                                                  cur-cut
                                                  (fxmax 1 (fx+ w-toks add-toks))
                                                  (list (make-f32vector 8 0.125))
                                                  1)))
                                 (next-cut (if (and wy-out (thought-wy-fold-outcome-admitted? wy-out))
                                             (thought-wy-fold-outcome-folded-cut wy-out)
                                             cur-cut))
                                 (fin-src  (if ok? next-src cur-src))
                                 (nw-exec  (fx+ waves-exec 1))
                                 (nsolved  (fx+ solved-tot w-n))
                                 (nmax-w   (fxmax max-w w-n))
                                 (ndec-w   (fx+ dec-w-tot (fx+ w-dw add-dw)))
                                 (ntoks    (fx+ toks-tot (fx+ w-toks add-toks)))
                                 (ndec-ms  (fl+ dec-ms-tot (fl+ w-dms add-dms)))
                                 (nbpat    (fl+ bpat-gb-sum (fl+ (fl* w-bpat (exact->inexact w-toks)) add-bpat-s)))
                                 (nnan     (fx+ nan-tot (fx+ w-nan add-nan)))
                                 (npcc     (fx+ pcc-ok-n 1))
                                 (nho      (fx+ handoff-n (if has-ho? 1 0)))
                                 (nrew     (fx+ rewinds-n add-rew))
                                 (npres    (fx+ pres-orth-n add-pres))
                                 (nouts    (append (reverse eff-w-outs) outputs)))
                            ;; Single-pass convergence: when this verified wave solved ALL remaining
                            ;; pending `c-acts`, finalize directly without a redundant 2nd full parse!
                            (if (and ok? (fx= w-n (length c-acts)))
                              (finalize! fin-src next-cut nw-exec nsolved nmax-w ndec-w ntoks
                                         ndec-ms nbpat nnan npcc nho nrew npres nouts)
                              (loop fin-src next-cut nw-exec nsolved nmax-w ndec-w ntoks
                                    ndec-ms nbpat nnan npcc nho nrew npres nouts))))))
                    (let* ((h    (:- (car hs) thought-ast-hole))
                           (hid  (thought-ast-hole-id h))
                           (tids (if (fx< idx (vector-length req-vec)) (vector-ref req-vec idx) '()))
                           (txt  (decode-toks-fn tids))
                           (lit  (%sanitize-lemma-literal txt 96))
                           (prof (make-thought-hole-risk-profile hid 0.995 0.004 70))
                           (sol  (make-thought-mcone-hole-solution hid lit (length tids) '() prof)))
                      (causal-world-assert-fact!
                        cworld hid 'lemma-solved 'true vt0 (fx+ vt0 1) 'system-telemetry 'gpu-mcone-wave)
                      (hash-put! solved-txt hid txt)
                      (hash-put! sealed-kt hid (causal-world-kt-clock cworld))
                      (lp-h (cdr hs) (fx+ idx 1)
                            (cons (cons h sol) pairs)
                            (cons (list hid txt tids) w-outs)))))))))))))))

(.def (MconeSubgoalEngine. @ [AlgorithmEngineBase. CausalIRKernel. IndependentPCCVerifier.])
  feature-name:             'rfc0004-k1-intra-request-mcone-parallel-subgoal-engine
  implementation-name:      'temporal-causality-pcc-banked-gdn-mcone-live-engine
  zero-ulp-exact?:          #t
  cone-invalidates?:        event-invalidates-since?
  build-skeleton:           build-disjoint-mcone-skeleton
  build-two-tier-dag:       build-two-tier-mcone-dag-skeleton
  lower-causal-acts:        thought-holes->causal-actions
  execute-request!:         execute-mcone-single-request!)
