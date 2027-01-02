;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules (`FP-1a/1d/1e` + `ND-1a/1b/1d/1e`): Fused Speculative
;;; Query-Prefill-Verify (`FPV`) Wave Executor, Cold-Start Grounded Linear &
;;; Multi-Branch Tree `Cold-FPV` with Online Relational Quotient Style Lifting
;;; (`ParametricStyleLifter.`), & Epoch-Isolated Focal-Fact / Query BPE Memoizer
;;; (`runtime/residency/holographic-fused-prefill-verify.ss`).
;;;
;;; Eliminates the redundant separate `qpf` + `W0` full-model forward pass AND
;;; collapses BOTH:
;;;   - Cold unseen grounded queries (`Cold-FPV`: linear `B <= 64` on GDN+Attn,
;;;     prefix-shared multi-branch tree `B <= 64` on pure-Attn/MoE) seeded
;;;     directly from defeat-fenced ORG/GQL focal clauses + `:PROPERTIES:`,
;;;     self-calibrated online via zero-value-leakage style anti-unification;
;;;   - Warm scoped queries (`FPV` Trace-JIT 1-wave verification);
;;; while strictly guaranteeing:
;;;   - `0` prompt tokens leaked into reply, unconditionally `0-ULP` exact
;;;     first-token spine (`b = fpl`), exact post-EOS truncation purity,
;;;     `0` draft tax on ungrounded prose (`ND-1e`), exact wall conservation.
;;;
;;; Strict boundaries: ZERO C/FFI imports, ZERO model/token hardcodes, ZERO raw mutexes.

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure
        :tao3k/kontinuum/std/lease/full-line-nodecode-closure
        :tao3k/kontinuum/std/lease/dependent-tier-fpv-and-zero-spill-moe
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/grouped-gemm-policy
                 WavefrontGroupedGemmPolicy. wavefront-ple-cold-fpv-admissible?)
        :tao3k/kontinuum/std/lease/hotcore-invariant-prefix-and-cold-fpv
        :tao3k/kontinuum/std/lease/granular-list-fold-and-cold-subslice
        :tao3k/kontinuum/std/lease/tight-causality-cold-convergence
        :tao3k/kontinuum/std/lease/tight-moe-zero-spill-and-title-cold-subslice
        (only-in :tao3k/kontinuum/std/lease/emmu-kv-followup-closure
                 ef-query-strip-bos-count)
        (only-in :tao3k/kontinuum/std/lease/persistent-branch-kv-packstore-closure
                 pb-partial-residency-recurrent-cold-fpv-budget)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/policy
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
                 current-epistemic-collapse-think-oopp-spec)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/device-program
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver? pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-be-env-cap
                 pre-wired-expert-slab-driver-layers
                 pre-wired-slab-layer-n-experts)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner with-six-law-oopp-context)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert.)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+
                 +six-law-track-star-causal-routed-top-m+)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/controller
        (only-in :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
                 certified-super32-bank certified-super32-bank?
                 certified-super32-bank-sync-full! certified-super32-bank-prepare-step!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-coupling
                 trace-jit-wave-bridge trace-jit-wave-bridge?
                 trace-jit-wave-bridge-scoped-store
                 trace-jit-model-fingerprint-from-graph
                 trace-jit-bridge-set-eos-ids!
                 trace-jit-bridge-set-context-scope!
                 trace-jit-bridge-observe-committed!
                 trace-jit-bridge-flush-tail!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/holographic-scoped-trace-cache
                 hc-scoped-trace-store-peek)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-context-wave-coupling
                 epistemic-context-wave-bridge?
                 epistemic-context-bridge-seed-grounded-nodes!
                 epistemic-context-bridge-seed-prompt!
                 epistemic-context-bridge-seed-focal-facts!
                 epistemic-context-bridge-set-thought-delimiters!
                 epistemic-context-bridge-begin-turn!
                 epistemic-context-bridge-observe-committed!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
                 jacobi-device-driver-tenc jacobi-device-driver-has-ple? jacobi-device-exec-wave!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter
                 mb-pool-reset! mb-pool-seed-tokens! mb-pool-sync-ring-tail!
                 suffix-drafter-reset! suffix-drafter-seed-tokens! suffix-drafter-observe-token!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
                 epistemic-wave-session
                 epistemic-wave-session-mb-pool epistemic-wave-session-suffix-drv
                 epistemic-wave-session-epistemic-ctx-opt epistemic-wave-session-trace-jit-opt
                 epistemic-wave-session-total-waves epistemic-wave-session-total-waves-set!
                 epistemic-wave-session-total-tokens epistemic-wave-session-total-tokens-set!
                 epistemic-wave-session-turn-tokens-emitted epistemic-wave-session-turn-tokens-emitted-set!
                 epistemic-wave-session-accept-streak epistemic-wave-session-accept-streak-set!
                 mb-pool-observe-token!
                 pb-session-begin-turn! pb-session-seed-tokens! pb-session-seed-delta-tokens!)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-admission-gate
                 epistemic-fnv1a-64-normalized)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
                 epistemic-causal-cut-plan
                 epistemic-causal-cut-plan-focal-ids
                 epistemic-causal-cut-plan-shadowed-ids)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-nodecode-template-lifter
        (only-in "epistemic-chat-ics-emmu-kv-store.ss"
                 ics-tenant-scope-domain-id)
        "epistemic-session-warmup.ss"
        "cross-turn-cartridge.ss"
        "epistemic-chat-session.ss")

(export
  (struct-out fp-session-memo)
  fp-session-memo-create
  fp-session-memo-flush-epoch!
  fp-session-memo-encode-query!
  fp-session-memo-encode-focal-fact!
  fp-execute-fused-query-verify-turn!
  fp-session-memo-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(def (%list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((cur xs) (i 0))
      (when (fx< i n)
        (s32vector-set! v i (:- (car cur) :fixnum))
        (lp (cdr cur) (fx+ i 1))))
    v))

(def (%take-first (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (rem k) (acc '()))
    (if (or (fx<= rem 0) (null? cur))
      (reverse acc)
      (lp (cdr cur) (fx- rem 1) (cons (car cur) acc)))))

;; Strip internal chat wire header `\x01;role\x02;` so lexical clause ranking sees pure user text.
(def (%strip-wire-role-prefix (s : :string)) => :string
  (let ((n (string-length s)))
    (if (and (fx> n 0) (char=? (string-ref s 0) #\x01))
      (let lp ((i 1))
        (cond ((fx>= i n) s)
              ((char=? (string-ref s i) #\x02) (substring s (fx+ i 1) n))
              (else (lp (fx+ i 1)))))
      s)))

(defstruct fp-session-memo
  ((live-epoch         : :fixnum)
   (query-ht           : :t)       ;; `u64 -> (cons fp-memo-key tok-list)`
   (focal-ht           : :t)       ;; `u64 -> (cons fp-memo-key tok-list)`
   (psos-warmed?       : :boolean)
   (fused-waves        : :fixnum)
   (fused-1wave-hit    : :fixnum)
   (fused-fallbacks    : :fixnum)
   (memo-hits          : :fixnum)
   (memo-misses        : :fixnum)
   ;; `ND-1a/1b/1c/1e` Full-Line No-Decode state & telemetry
   (style-lifter-opt   : :t)       ;; `#f` or `nd-style-lifter` fenced to `(model-fp, tenant-id)`
   (cold-fpv-waves     : :fixnum)
   (cold-fpv-tree-waves : :fixnum)
   (cold-fpv-1wave-hits : :fixnum)
   (cold-fpv-acc-toks  : :fixnum)
   (closed-set-hits    : :fixnum)
   (closed-set-escapes : :fixnum)
   ;; `ND-4d` Epoch-, Cut-Digest-, & Tenant-Fenced Drafter-Seed Memoization
   (seeded-cut-epoch   : :fixnum)
   (seeded-cut-digest  : :integer)
   (seeded-tenant-id   : :integer)
   (seeded-clauses     : :list)
   (drafter-seed-hits  : :fixnum)
   ;; Cold-tail BPE sub-slice seeding, prompt novelty guard & cached model BOS length
   (cold-drafter-seeds     : :fixnum)
   (cold-subslice-seeds    : :fixnum)
   (embedded-novelty-skips : :fixnum)
   (bos-len-opt            : :t)
   ;; Unified Epistemic Collapse Think/OOPP telemetry
   (think-collapse-turns   : :fixnum)
   (think-force-closes     : :fixnum)
   (think-natural-closes   : :fixnum)
   (think-tokens-total     : :fixnum)
   (answer-tokens-total    : :fixnum)
   (delta-drafter-skips    : :fixnum)
   (oopp-query-prefills    : :fixnum))
  transparent: #t
  final: #t)

(def (fp-session-memo-create (live-epoch : :fixnum := 1)) => fp-session-memo
  (make-fp-session-memo live-epoch (make-hash-table) (make-hash-table) #f 0 0 0 0 0 #f 0 0 0 0 0 0 0 0 0 '() 0 0 0 0 #f 0 0 0 0 0 0 0))

;; Strict `FP-1d` / `ND-4d` epoch-bump flush: zero stale BPE, focal-fact, or drafter cut-seed!
(def (fp-session-memo-flush-epoch! (m : fp-session-memo) (new-epoch : :fixnum)) => :void
  (set! (fp-session-memo-live-epoch m) new-epoch)
  (set! (fp-session-memo-query-ht m) (make-hash-table))
  (set! (fp-session-memo-focal-ht m) (make-hash-table))
  (set! (fp-session-memo-seeded-cut-epoch m) 0)
  (set! (fp-session-memo-seeded-cut-digest m) 0)
  (set! (fp-session-memo-seeded-tenant-id m) 0)
  (set! (fp-session-memo-seeded-clauses m) '())
  (let ((lf (fp-session-memo-style-lifter-opt m)))
    (when (nd-style-lifter? lf)
      (nd-style-lifter-reset-epoch! (:- lf nd-style-lifter) new-epoch)))
  (void))

(def (%ensure-style-lifter! (m : fp-session-memo) prog (tenant-id : :integer) (corpus-epoch : :fixnum))
  => nd-style-lifter
  (let* ((mfp (trace-jit-model-fingerprint-from-graph prog))
         (cur (fp-session-memo-style-lifter-opt m)))
    (if (and (nd-style-lifter? cur)
             (= (nd-style-lifter-model-fp (:- cur nd-style-lifter)) mfp)
             (= (nd-style-lifter-tenant-id (:- cur nd-style-lifter)) tenant-id))
      (:- cur nd-style-lifter)
      (let ((nl (create-nd-style-lifter mfp tenant-id corpus-epoch)))
        (set! (fp-session-memo-style-lifter-opt m) nl)
        nl))))

(def (%memo-put-bounded! ht key val) => :void
  (when (and (fx>= (hash-length ht) +fp-memo-max-entries+) (not (hash-key? ht key)))
    (let ((ks (hash-keys ht)))
      (when (pair? ks) (hash-remove! ht (car ks)))))
  (hash-put! ht key val)
  (void))

(def (%drop-leading-toks (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (rem k))
    (if (or (fx<= rem 0) (null? cur)) cur (lp (cdr cur) (fx- rem 1)))))

(def (%memo-probe-bos-len! (m : fp-session-memo) sess) => :fixnum
  (let ((cached (fp-session-memo-bos-len-opt m)))
    (if (fixnum? cached)
      (:- cached :fixnum)
      (let-values (((_eph _ct blen) (model-session-turn-boundary-tokens sess #f)))
        (let ((b (:- blen :fixnum)))
          (set! (fp-session-memo-bos-len-opt m) b)
          b)))))

;; Model-blind, epoch-, digest-, and thinking-flag-isolated query BPE encoder (`EF-1`).
;; Auto-frames plain user prompts into chat-turn delimiters (`\x01;user\x02;...`) unless
;; `raw-completion?: #t`, and strips strictly `bos-len` leading tokens (`0` on BOS-free
;; models like Qwen4/OpenJEV, `1` on BOS models like Gemma-4) when mounting onto a cut!
(def (fp-session-memo-encode-query!
       (m : fp-session-memo)
       sess
       (prompt-text : :string)
       (active-cut-len : :fixnum)
       (enable-thinking? : :boolean)
       (corpus-epoch : :fixnum)
       raw-completion?: (raw-completion? : :boolean := #f)) => :list
  (when (not (fx= corpus-epoch (fp-session-memo-live-epoch m)))
    (fp-session-memo-flush-epoch! m corpus-epoch))
  (let* ((has-cut? (fx> active-cut-len 0))
         (dig      (epistemic-fnv1a-64-normalized
                     (string-append (if has-cut? "C:" "0:")
                                    (if raw-completion? "R:" "F:")
                                    prompt-text)))
         (rkey     (make-fp-memo-key corpus-epoch dig enable-thinking?))
         (hkey     (if enable-thinking? (bitwise-xor dig #x517CC1B727220A95) dig))
         (hit      (hash-ref (fp-session-memo-query-ht m) hkey #f)))
    (if (and (pair? hit) (fp-memo-hit-admissible? (car hit) rkey corpus-epoch))
      (begin
        (set! (fp-session-memo-memo-hits m) (fx+ (fp-session-memo-memo-hits m) 1))
        (cdr hit))
      (let* ((is-wire? (and (fx> (string-length prompt-text) 0)
                            (char=? (string-ref prompt-text 0) #\x01)))
             (q-raw    (if (and raw-completion? (not is-wire?))
                         (model-session-encode-text sess prompt-text)
                         (let* ((wire   (if is-wire? prompt-text (string-append "\x01;user\x02;" prompt-text)))
                                (ct     (model-session-encode-chat-tokens sess wire enable-thinking?))
                                (blen   (%memo-probe-bos-len! m sess))
                                (stripn (ef-query-strip-bos-count has-cut? blen)))
                           (%drop-leading-toks ct stripn)))))
        (set! (fp-session-memo-memo-misses m) (fx+ (fp-session-memo-memo-misses m) 1))
        (%memo-put-bounded! (fp-session-memo-query-ht m) hkey (cons rkey q-raw))
        q-raw))))

;; Epoch- and content-digest-isolated focal-fact tokenizer (`FP-1d`).
(def (fp-session-memo-encode-focal-fact!
       (m : fp-session-memo) sess (txt : :string) (corpus-epoch : :fixnum)) => :list
  (when (not (fx= corpus-epoch (fp-session-memo-live-epoch m)))
    (fp-session-memo-flush-epoch! m corpus-epoch))
  (let* ((dig  (epistemic-fnv1a-64-normalized txt))
         (rkey (make-fp-memo-key corpus-epoch dig #f))
         (hit  (hash-ref (fp-session-memo-focal-ht m) dig #f)))
    (if (and (pair? hit) (fp-memo-hit-admissible? (car hit) rkey corpus-epoch))
      (begin
        (set! (fp-session-memo-memo-hits m) (fx+ (fp-session-memo-memo-hits m) 1))
        (cdr hit))
      (let ((toks (model-session-encode-text sess txt)))
        (set! (fp-session-memo-memo-misses m) (fx+ (fp-session-memo-memo-misses m) 1))
        (%memo-put-bounded! (fp-session-memo-focal-ht m) dig (cons rkey toks))
        toks))))

(def (%safe-eos-ids sess) => :list
  (let ((raw (model-session-eos-ids sess))
        (vn  (model-session-vocab-size sess)))
    (let lp ((xs raw) (acc '())) => :list
      (if (null? xs)
        (:- (reverse acc) :list)
        (let* ((id (:- (car xs) :fixnum))
               (tx (if (and (fx>= id 0) (fx< id vn))
                     (model-session-decode-tokens->string sess (list id))
                     "")))
          (lp (cdr xs) (if (string=? tx "\"") acc (cons id acc))))))))

(def (%trim-eos-from-list (toks : :list) (eos-ids : :list) (max-k : :fixnum)) => :list
  (let lp ((xs toks) (k 0) (acc '()))
    (cond
      ((or (null? xs) (fx>= k max-k)) (reverse acc))
      ((memv (car xs) eos-ids) (reverse acc))
      (else (lp (cdr xs) (fx+ k 1) (cons (car xs) acc))))))

(def (%nd5-seed-cold-grounded-drafters!
       (memo : fp-session-memo) sess (ws : epistemic-wave-session)
       (lifter : nd-style-lifter) (corpus-epoch : :fixnum)
       (enable-thinking? : :boolean) (has-ple? : :boolean)
       (warm-hit? : :boolean) (ranked : :list) (embedded-val-cnt : :fixnum)
       (q-toks : :list) (last-tk : :fixnum) (eos-ids : :list) (max-tokens : :fixnum)
       force-lift?: (force-lift? : :boolean := #f)) => :void
  (when (and (not warm-hit?) (pair? ranked) (or force-lift? (not enable-thinking?)))
    (let* ((c-strs   (nd-style-lifter-synthesize-candidates
                       lifter #f ranked +nd5-max-cold-seed-candidates+))
           (sub-strs (nd8-derive-cold-subslice-strings c-strs +nd6-max-cold-subslice-seeds+))
           (cnt      (length sub-strs))
           (rk-n     (length ranked)))
      (when (nd6-cold-subslice-admissible?
              warm-hit? (and (not force-lift?) enable-thinking?) has-ple? #t #t 0 rk-n embedded-val-cnt cnt)
        (let ((mbp (epistemic-wave-session-mb-pool ws))
              (sxd (epistemic-wave-session-suffix-drv ws))
              (sep (if (pair? eos-ids) (:- (car eos-ids) :fixnum) 0))
              (cap (fxmax 16 max-tokens)))
          (for-each
            (lambda (cs)
              (let ((ct (%trim-eos-from-list
                          (fp-session-memo-encode-focal-fact! memo sess cs corpus-epoch)
                          eos-ids cap)))
                (when (pair? ct)
                  (let ((seq (cons last-tk (append ct (list sep)))))
                    (suffix-drafter-seed-tokens! sxd seq)
                    (mb-pool-seed-tokens! mbp seq)))))
            sub-strs)
          (mb-pool-sync-ring-tail! mbp (%list->s32 q-toks))
          (set! (fp-session-memo-cold-drafter-seeds memo)
            (fx+ (fp-session-memo-cold-drafter-seeds memo) 1))
          (set! (fp-session-memo-cold-subslice-seeds memo)
            (fx+ (fp-session-memo-cold-subslice-seeds memo) cnt))))))
  (void))

(def (%seed-all-drafters-before-wave!
       (memo : fp-session-memo) (drv : epistemic-chat-driver)
       (corpus-epoch : :fixnum) (cut-digest : :integer) (trace-scope-digest : :integer) (ten-id : :integer) (cut-tokens : :list)
       (q-toks : :list) (prompt-text : :string)
       (tenant : :t) (cplan : epistemic-causal-cut-plan)
       (proj-ht : :t) (raw-text-by-id : :t)
       (th-pr : :pair) (th-del : :list) (same-cut? : :boolean) (all-cl : :list)) => :void
  (let* ((sess  (epistemic-chat-driver-sess drv))
         (ws    (epistemic-chat-driver-wave-sess drv))
         (ftape (append cut-tokens q-toks))
         (s32   (%list->s32 ftape)))
    (set! (epistemic-chat-driver-tape-ids drv) ftape)
    (if (ect-drafter-delta-seed-admissible?
          same-cut? (epistemic-chat-driver-drafter-seeded? drv)
          (length cut-tokens) (length q-toks))
      (begin
        (pb-session-seed-delta-tokens! ws s32 (length cut-tokens))
        (set! (fp-session-memo-delta-drafter-skips memo)
          (fx+ (fp-session-memo-delta-drafter-skips memo) 1)))
      (begin
        (mb-pool-reset! (epistemic-wave-session-mb-pool ws))
        (suffix-drafter-reset! (epistemic-wave-session-suffix-drv ws))
        (pb-session-seed-tokens! ws s32)
        (set! (epistemic-chat-driver-drafter-seeded? drv) #t)))
    (let ((ecb (epistemic-wave-session-epistemic-ctx-opt ws)))
      (when (epistemic-context-wave-bridge? ecb)
        (let ((dom (ics-tenant-scope-domain-id tenant)))
          (unless same-cut?
            (let* ((sh-id (epistemic-causal-cut-plan-shadowed-ids cplan))
                   (g-nd  (vector dom #f #f cut-tokens))
                   (sh-ns (map (lambda (_sid) (vector dom #f #t '())) sh-id))
                   (f-ids (epistemic-causal-cut-plan-focal-ids cplan))
                   (f-sps (map (lambda (fid)
                                 (let ((sh? (and (member fid sh-id) #t)))
                                   (vector dom #t #f sh?
                                           (hash-ref proj-ht fid (hash-ref raw-text-by-id fid "")))))
                               f-ids)))
              (epistemic-context-bridge-seed-grounded-nodes! ecb dom (cons g-nd sh-ns) clear-prev?: #t)
              (let* ((s-no    (cdr th-pr))
                     (has-th? (and (pair? th-del) (pair? s-no)))
                     (c-tok   (if has-th? (list-ref s-no (fx- (length s-no) 1)) -1))
                     (o-tok   (if has-th? (car th-del) -1)))
                (epistemic-context-bridge-set-thought-delimiters! ecb o-tok c-tok))
              (epistemic-context-bridge-seed-focal-facts!
                ecb dom f-sps
                (lambda (txt) (fp-session-memo-encode-focal-fact! memo sess txt corpus-epoch))
                clear-prev?: #t)
              (set! (fp-session-memo-seeded-cut-epoch memo) corpus-epoch)
              (set! (fp-session-memo-seeded-cut-digest memo) cut-digest)
              (set! (fp-session-memo-seeded-tenant-id memo) ten-id)
              (set! (fp-session-memo-seeded-clauses memo) all-cl)))
          (epistemic-context-bridge-seed-prompt! ecb q-toks clear-prev?: #f)
          (epistemic-context-bridge-begin-turn! ecb))))
    (let ((tjb (epistemic-wave-session-trace-jit-opt ws)))
      (when (trace-jit-wave-bridge? tjb)
        (trace-jit-bridge-set-context-scope!
          (:- tjb trace-jit-wave-bridge) corpus-epoch trace-scope-digest
          (epistemic-fnv1a-64-normalized prompt-text)))))
  (void))

(def (%run-tail-decode-ect!
       (memo : fp-session-memo) (drv : epistemic-chat-driver)
       (max-gen : :fixnum) (enable-thinking? : :boolean)
       (caller-rk : :fixnum) (th-pr : :pair) (eos-ids : :list)
       (ranked : :list) (lifter : nd-style-lifter) (corpus-epoch : :fixnum)
       (has-ple? : :boolean) (warm-hit? : :boolean) (emb-cnt : :fixnum)
       (q-toks : :list)
       init-emitted: (init-emitted : :list := '()))
  (if (or (not enable-thinking?) (fx<= max-gen 0))
    (epistemic-chat-generate-turn! drv max-gen)
    (let* ((sess    (epistemic-chat-driver-sess drv))
           (prog    (model-session-graph sess))
           (ws      (epistemic-chat-driver-wave-sess drv))
           (jdrv    (epistemic-chat-driver-jdrv drv))
           (cart    (epistemic-chat-driver-cartridge drv))
           (close-t (ect-extract-close-think-tokens (car th-pr) (cdr th-pr)))
           (targets (map (lambda (c) (nd-grounded-clause-val-phrase (:- c nd-grounded-clause))) ranked)))
      (let-values (((rids last-tk dms nan-c tst)
                    (ect-run-think-collapse-decode!
                      prog ws jdrv (epistemic-chat-driver-cur-tok drv) max-gen eos-ids
                      (lambda (ids) (model-session-decode-tokens->string sess ids))
                      caller-rk close-t targets
                      (lambda (ctmp n-acc) (cross-turn-record-committed-span! cart ctmp 0 n-acc))
                      (lambda (ans-last-tk)
                        (%nd5-seed-cold-grounded-drafters!
                          memo sess ws lifter corpus-epoch #t has-ple? warm-hit?
                          ranked emb-cnt q-toks ans-last-tk eos-ids max-gen force-lift?: #t))
                      init-emitted: init-emitted
                      super32-bank-opt: (epistemic-chat-driver-super32-bank drv))))
        (set! (epistemic-chat-driver-cur-tok drv) last-tk)
        (set! (epistemic-chat-driver-tape-ids drv) (append (epistemic-chat-driver-tape-ids drv) rids))
        (set! (epistemic-chat-driver-total-dec-ms drv) (fl+ (epistemic-chat-driver-total-dec-ms drv) dms))
        (set! (epistemic-chat-driver-total-dec-toks drv) (fx+ (epistemic-chat-driver-total-dec-toks drv) (length rids)))
        (cross-turn-capture-checkpoint! cart last-tk)
        (epistemic-session-quiescent-promote-turn-end! prog)
        (set! (fp-session-memo-think-collapse-turns memo) (fx+ (fp-session-memo-think-collapse-turns memo) 1))
        (when (ect-think-collapse-stats-force-closed? tst)
          (set! (fp-session-memo-think-force-closes memo) (fx+ (fp-session-memo-think-force-closes memo) 1)))
        (when (ect-think-collapse-stats-natural-closed? tst)
          (set! (fp-session-memo-think-natural-closes memo) (fx+ (fp-session-memo-think-natural-closes memo) 1)))
        (set! (fp-session-memo-think-tokens-total memo)
          (fx+ (fp-session-memo-think-tokens-total memo) (ect-think-collapse-stats-think-tokens tst)))
        (set! (fp-session-memo-answer-tokens-total memo)
          (fx+ (fp-session-memo-answer-tokens-total memo) (ect-think-collapse-stats-answer-tokens tst)))
        (values (model-session-decode-tokens->string sess rids) rids dms nan-c)))))

;; Execute ONE unified Fused Query-Prefill-Verify + Epistemic Collapse Turn.
;; Returns `(values reply-text reply-ids qpf-ms dec-ms)`.
(def (fp-execute-fused-query-verify-turn!
       (memo : fp-session-memo)
       (drv : epistemic-chat-driver)
       (corpus-epoch : :fixnum)
       (cut-digest : :integer)
       (cut-tokens : :list)
       (active-cut-len : :fixnum)
       (q-toks : :list)
       (prompt-text : :string)
       (max-tokens : :fixnum)
       cert
       tenant
       (cplan : epistemic-causal-cut-plan)
       proj-ht
       raw-text-by-id
       th-pr
       th-del
       super32-bank-opt
       (enable-thinking? : :boolean := #f)
       (trace-scope-digest-opt #f))
  (let* ((sess     (epistemic-chat-driver-sess drv))
         (prog     (model-session-graph sess))
         (jdrv     (epistemic-chat-driver-jdrv drv))
         (tenc     (jacobi-device-driver-tenc jdrv))
         (ws       (epistemic-chat-driver-wave-sess drv))
         (tjb      (epistemic-wave-session-trace-jit-opt ws))
         (q-len    (length q-toks))
         (q-pf-n   (fp-forced-prefix-len q-len))
         (last-tk  (if (fx> q-len 0) (list-ref q-toks q-pf-n) 0))
         (eos-ids  (%safe-eos-ids sess))
         (has-rec? (and (gpu-prog-has-recurrent? prog) #t))
         (has-ple? (and (jacobi-device-driver-has-ple? jdrv) #t))
         (dom-str  (ics-tenant-scope-domain-id tenant))
         (ten-id   (epistemic-fnv1a-64-normalized dom-str))
         (lifter   (%ensure-style-lifter! memo prog ten-id corpus-epoch))
         (same-cut? (nd4-drafter-cut-seed-hit?
                      (fx> (fp-session-memo-seeded-cut-epoch memo) 0)
                      (fp-session-memo-seeded-cut-epoch memo) corpus-epoch
                      (fp-session-memo-seeded-cut-digest memo) cut-digest
                      (fp-session-memo-seeded-tenant-id memo) ten-id))
         (all-cl   (if same-cut?
                     (begin
                       (set! (fp-session-memo-drafter-seed-hits memo)
                         (fx+ (fp-session-memo-drafter-seed-hits memo) 1))
                       (fp-session-memo-seeded-clauses memo))
                     (let* ((sh-ids (epistemic-causal-cut-plan-shadowed-ids cplan))
                            (f-ids  (epistemic-causal-cut-plan-focal-ids cplan))
                            (nd-fspecs (map (lambda (fid)
                                              (vector ten-id #t #f (and (member fid sh-ids) #t)
                                                      (hash-ref proj-ht fid (hash-ref raw-text-by-id fid ""))))
                                            f-ids)))
                       (nd-extract-grounded-clauses ten-id nd-fspecs))))
         (clean-q  (%strip-wire-role-prefix prompt-text))
         (ranked   (nd-rank-clauses-for-query all-cl clean-q 3))
         (emb-cnt  (nd6-count-embedded-values-in-prompt
                     clean-q (map (lambda (c) (nd-grounded-clause-val-phrase (:- c nd-grounded-clause))) ranked)))
         (novel?   (nd6-cold-fpv-prompt-novelty-admissible? (length ranked) emb-cnt)))
    (%seed-all-drafters-before-wave!
      memo drv corpus-epoch cut-digest (if (integer? trace-scope-digest-opt) trace-scope-digest-opt cut-digest)
      ten-id cut-tokens q-toks prompt-text
      tenant cplan proj-ht raw-text-by-id th-pr th-del same-cut? all-cl)
    ;; 1. Peek warm scoped Trace-JIT trajectory; else synthesize `ND-1a/1b` Cold-FPV plan!
    (let* ((max-d    (fxmin max-tokens (fxmax 0 (fx- +fp-max-fused-nodes+ q-len))))
           (raw-d    (and (trace-jit-wave-bridge? tjb) (fx> max-d 0)
                          (hc-scoped-trace-store-peek
                            (trace-jit-wave-bridge-scoped-store (:- tjb trace-jit-wave-bridge))
                            0 (fxmin +fp-max-fused-nodes+ (fx+ max-d 1)))))
           (warm-n   (if (u32vector? raw-d)
                       (let* ((rv (:- raw-d :u32vector))
                              (rn (u32vector-length rv)))
                         (let trim ((i 0))
                           (cond
                             ((or (fx>= i rn) (fx>= i max-d)) i)
                             ((memv (u32vector-ref rv i) eos-ids) i)
                             (else (trim (fx+ i 1))))))
                       0))
           (warm-hit? (fx> warm-n 0))
           (v-toks   (make-s32vector +fp-max-fused-nodes+ 0))
           (v-pars   (make-s32vector +fp-max-fused-nodes+ -1)))
      (let-values (((tot-b draft-n is-tree? cold-used?)
                    (cond
                      (warm-hit?
                       (let qlp ((xs q-toks) (i 0))
                         (when (pair? xs)
                           (s32vector-set! v-toks i (:- (car xs) :fixnum))
                           (s32vector-set! v-pars i (fx- i 1))
                           (qlp (cdr xs) (fx+ i 1))))
                       (let ((rv (:- raw-d :u32vector)))
                         (do ((j 0 (fx+ j 1))) ((fx>= j warm-n))
                           (let ((idx (fx+ q-len j)))
                             (s32vector-set! v-toks idx (u32vector-ref rv j))
                             (s32vector-set! v-pars idx (fx- idx 1)))))
                       (values (fx+ q-len warm-n) warm-n #f #f))
                      ((and (fx>= q-len 2) (fx> max-d 0) (not enable-thinking?))
                       (let* ((pdrv    (pre-wired-expert-slab-driver-for-prog prog))
                              (env-cap (if (pre-wired-expert-slab-driver? pdrv)
                                         (pre-wired-expert-slab-driver-be-env-cap pdrv)
                                         0))
                              (n-exp   (if (and (pre-wired-expert-slab-driver? pdrv)
                                                (fx> (vector-length (pre-wired-expert-slab-driver-layers pdrv)) 0))
                                         (pre-wired-slab-layer-n-experts
                                           (vector-ref (pre-wired-expert-slab-driver-layers pdrv) 0))
                                         0))
                              (raw-bud (if (and (pair? ranked) (not novel?))
                                         0
                                         (nd-cold-draft-budget
                                           (length ranked) (nd-style-lifter-miss-streak lifter) max-d #f)))
                              (cbudget (pb-partial-residency-recurrent-cold-fpv-budget
                                         has-rec? env-cap n-exp #f
                                         (nd-style-lifter-cold-hits lifter) raw-bud)))
                         (if (fx<= cbudget 0)
                           (begin
                             (cond
                               ((null? ranked)
                                (set! (nd-style-lifter-ungrounded-skips lifter)
                                  (fx+ (nd-style-lifter-ungrounded-skips lifter) 1)))
                               ((not novel?)
                                (set! (fp-session-memo-embedded-novelty-skips memo)
                                  (fx+ (fp-session-memo-embedded-novelty-skips memo) 1)))
                               (else
                                (set! (nd-style-lifter-breaker-skips lifter)
                                  (fx+ (nd-style-lifter-breaker-skips lifter) 1))))
                             (let qlp ((xs q-toks) (i 0))
                               (when (pair? xs)
                                 (s32vector-set! v-toks i (:- (car xs) :fixnum))
                                 (s32vector-set! v-pars i (fx- i 1))
                                 (qlp (cdr xs) (fx+ i 1))))
                             (values q-len 0 #f #f))
                           (let* ((allow-tr? (and (not has-rec?) (not has-ple?)))
                                  (eff-cap   (nd8-cold-fpv-effective-node-cap allow-tr? env-cap q-len))
                                  (tree-cap  (if allow-tr?
                                               (fxmax cbudget (fxmax 0 (fx- eff-cap q-len)))
                                               cbudget))
                                  (c-strs    (nd-style-lifter-synthesize-candidates
                                               lifter enable-thinking? ranked (if allow-tr? 4 1)))
                                  (c-tlists  (map (lambda (cs)
                                                    (%trim-eos-from-list
                                                      (fp-session-memo-encode-focal-fact! memo sess cs corpus-epoch)
                                                      eos-ids cbudget))
                                                  c-strs)))
                             (let-values (((nb dn tr?)
                                           (nd-build-cold-fpv-plan!
                                             q-toks c-tlists v-toks v-pars
                                             (fxmin eff-cap (fx+ q-len tree-cap))
                                             allow-tr?)))
                               (values nb dn tr? (fx> dn 0)))))))
                      (else
                       (let qlp ((xs q-toks) (i 0))
                         (when (and (pair? xs) (fx< i +fp-max-fused-nodes+))
                           (s32vector-set! v-toks i (:- (car xs) :fixnum))
                           (s32vector-set! v-pars i (fx- i 1))
                           (qlp (cdr xs) (fx+ i 1))))
                       (values q-len 0 #f #f)))))
        (let ((admit? (and (fx> max-tokens 0)
                           (fx> tot-b 0)
                           (wavefront-ple-cold-fpv-admissible?
                             active-cut-len q-len draft-n (gpu-prog-max-seq prog)
                             is-tree? has-rec? has-ple?
                             (and (.@ WavefrontGroupedGemmPolicy. ple-linear-cold-fpv-enabled) #t)
                             (and (.@ WavefrontGroupedGemmPolicy. ple-tree-cold-fpv-forbidden) #t))
                           (nd-lmhead-tail-slice-valid? q-len draft-n q-pf-n (fx- tot-b q-pf-n)))))
          (if (not admit?)
            ;; Non-slab query prefill fallback (`q-len > 64`): admit pyramidal OOPP
            ;; when `cert < ZeroUlpExact` and chunk length meets architecture floor!
            (let* ((q-pfx (%take-first q-toks q-pf-n))
                   (tot-p (fx+ active-cut-len q-pf-n))
                   (crk   (ect-cert->rank cert))
                   (sp    (current-epistemic-collapse-think-oopp-spec))
                   (oopp? (ect-query-prefill-oopp-admissible?
                            crk #f q-pf-n has-rec?
                            (:- (.@ sp query-oopp-min-gqa-tokens) :fixnum)
                            (:- (.@ sp query-oopp-min-rec-tokens) :fixnum)))
                   (tp0   (%now-ms)))
              (set! (fp-session-memo-fused-fallbacks memo) (fx+ (fp-session-memo-fused-fallbacks memo) 1))
              (when oopp?
                (set! (fp-session-memo-oopp-query-prefills memo)
                  (fx+ (fp-session-memo-oopp-query-prefills memo) 1)))
              (with-six-law-oopp-context
                (lambda () (model-session-prefill-delta! sess (%list->s32 q-pfx) tot-p))
                verify-track: (if oopp? +six-law-track-star-causal-routed-top-m+ +six-law-track-flat-strict-zero-ulp+)
                capturing-emmu-slab?: (not oopp?))
              (when (and super32-bank-opt (certified-super32-bank? super32-bank-opt) (fx> tot-p 32))
                (certified-super32-bank-sync-full! (:- super32-bank-opt certified-super32-bank) tot-p))
              (let ((qpf-ms (flmax 0.0 (fl- (%now-ms) tp0))))
                (when (nd8-lazy-pso-warmup-required? (fp-session-memo-psos-warmed? memo) #f)
                  (epistemic-session-warmup-decode-psos! prog tenc '(1 4 8))
                  (set! (fp-session-memo-psos-warmed? memo) #t))
                (set! (epistemic-chat-driver-cur-tok drv) last-tk)
                (let-values (((rtxt rids dms _nan)
                              (%run-tail-decode-ect!
                                memo drv max-tokens enable-thinking? crk th-pr eos-ids
                                ranked lifter corpus-epoch has-ple? warm-hit? emb-cnt q-toks)))
                  (when (trace-jit-wave-bridge? tjb)
                    (trace-jit-bridge-flush-tail! (:- tjb trace-jit-wave-bridge)))
                  (when (pair? ranked)
                    (nd-style-lifter-observe-turn! lifter enable-thinking? ranked rtxt))
                  (values rtxt rids qpf-ms dms))))
            ;; Atomic Fused Query-Prefill-Verify GPU wave + unified Think/Answer collapse!
            (let ((out-a (make-s32vector +fp-max-fused-nodes+ 0))
                  (crk   (ect-cert->rank cert)))
              (when (trace-jit-wave-bridge? tjb)
                (trace-jit-bridge-set-eos-ids! (:- tjb trace-jit-wave-bridge) eos-ids))
              (pb-session-begin-turn! ws)
              (when enable-thinking? (ect-sync-phase-pdrv-cert! prog crk #t))
              (let* ((t0 (now-ms-exact))
                     (exec-fn (lambda ()
                                (parameterize ((current-fused-prefill-spine-row q-pf-n))
                                  (jacobi-device-exec-wave! jdrv v-toks v-pars tot-b out-a 0 tot-b q-pf-n)))))
                (let-values (((n-acc nanf _jn _dr)
                              (dynamic-wind
                                void
                                (lambda ()
                                  (if (eq? cert ZeroUlpExactCert.)
                                    (with-six-law-oopp-context
                                      exec-fn
                                      verify-track: +six-law-track-flat-strict-zero-ulp+
                                      capturing-emmu-slab?: #t)
                                    (exec-fn)))
                                (lambda ()
                                  (when enable-thinking? (ect-sync-phase-pdrv-cert! prog crk #f))))))
                  (let* ((fms   (flmax 0.001 (fl- (now-ms-exact) t0)))
                         (n-gen (fxmax 0 (fx- n-acc q-pf-n))))
                    (set! (fp-session-memo-fused-waves memo) (fx+ (fp-session-memo-fused-waves memo) 1))
                    (when cold-used?
                      (set! (fp-session-memo-cold-fpv-waves memo) (fx+ (fp-session-memo-cold-fpv-waves memo) 1))
                      (when is-tree?
                        (set! (fp-session-memo-cold-fpv-tree-waves memo)
                          (fx+ (fp-session-memo-cold-fpv-tree-waves memo) 1)))
                      (set! (fp-session-memo-cold-fpv-acc-toks memo)
                        (fx+ (fp-session-memo-cold-fpv-acc-toks memo) n-gen))
                      (nd-style-lifter-record-cold-outcome! lifter draft-n n-gen))
                    (if (or (fx> nanf 0) (not (fp-reply-slice-valid? q-len n-acc q-pf-n n-gen)))
                      (begin
                        (when (trace-jit-wave-bridge? tjb)
                          (trace-jit-bridge-flush-tail! (:- tjb trace-jit-wave-bridge)))
                        (values "" '() (fp-fused-qpf-share-ms fms q-pf-n 0) fms))
                      (let* ((rep-s32 (make-s32vector n-gen 0))
                             (eos-rel (let sc ((i 0))
                                        (if (fx>= i n-gen) -1
                                          (let ((tk (s32vector-ref out-a (fx+ q-pf-n i))))
                                            (s32vector-set! rep-s32 i tk)
                                            (if (memv tk eos-ids) i (sc (fx+ i 1)))))))
                             (eos-hit? (fx>= eos-rel 0))
                             (emit-n   (fp-post-eos-truncated-len (fxmin n-gen max-tokens) eos-hit? eos-rel))
                             (emit-ids (let mk ((i 0) (acc '()))
                                         (if (fx>= i emit-n) (reverse acc)
                                           (mk (fx+ i 1) (cons (s32vector-ref rep-s32 i) acc)))))
                             (q-share  (fp-fused-qpf-share-ms fms q-pf-n n-gen))
                             (d-share  (fp-fused-dec-share-ms fms q-pf-n n-gen))
                             (done?    (or eos-hit? (fx>= emit-n max-tokens))))
                        ;; Keep Wave Session, Trace-JIT, Suffix, Multi-Branch Pool, ECB & Cartridge 100% synced!
                        (epistemic-wave-session-total-waves-set! ws (fx+ (epistemic-wave-session-total-waves ws) 1))
                        (epistemic-wave-session-total-tokens-set! ws (fx+ (epistemic-wave-session-total-tokens ws) n-gen))
                        (epistemic-wave-session-turn-tokens-emitted-set! ws (fx+ (epistemic-wave-session-turn-tokens-emitted ws) emit-n))
                        (when (and (fx> draft-n 0) (fx>= n-gen 2))
                          (epistemic-wave-session-accept-streak-set! ws (fx+ (epistemic-wave-session-accept-streak ws) 1)))
                        (when (trace-jit-wave-bridge? tjb)
                          (trace-jit-bridge-observe-committed!
                            (:- tjb trace-jit-wave-bridge) last-tk rep-s32 n-gen warm-hit? #f))
                        ;; `ND-5d` / `ND-6c`: On cold turns needing tail waves, seed defeat-fenced
                        ;; grounded BPE-clean sub-slices into per-turn drafters BEFORE observing `emit-ids`!
                        (unless done?
                          (%nd5-seed-cold-grounded-drafters!
                            memo sess ws lifter corpus-epoch enable-thinking? has-ple?
                            warm-hit? ranked emb-cnt q-toks last-tk eos-ids max-tokens))
                        (let ((mbp (epistemic-wave-session-mb-pool ws))
                              (sxd (epistemic-wave-session-suffix-drv ws))
                              (ecb (epistemic-wave-session-epistemic-ctx-opt ws)))
                          (do ((i 0 (fx+ i 1))) ((fx>= i emit-n))
                            (let ((tk (s32vector-ref rep-s32 i)))
                              (mb-pool-observe-token! mbp tk)
                              (suffix-drafter-observe-token! sxd tk)))
                          ;; `ND-1e` Fix: pass true `proposed-n = (+ 1 draft-n)` (never `last-tk`!)
                          (when (and (epistemic-context-wave-bridge? ecb) (fx> emit-n 0))
                            (epistemic-context-bridge-observe-committed! ecb (fx+ 1 draft-n) rep-s32 emit-n)))
                        (if done?
                          (let ((ftxt (model-session-decode-tokens->string sess emit-ids)))
                            (set! (fp-session-memo-fused-1wave-hit memo) (fx+ (fp-session-memo-fused-1wave-hit memo) 1))
                            (when cold-used?
                              (set! (fp-session-memo-cold-fpv-1wave-hits memo)
                                (fx+ (fp-session-memo-cold-fpv-1wave-hits memo) 1)))
                            (when (trace-jit-wave-bridge? tjb)
                              (trace-jit-bridge-flush-tail! (:- tjb trace-jit-wave-bridge)))
                            (when (pair? ranked)
                              (nd-style-lifter-observe-turn! lifter enable-thinking? ranked ftxt))
                            (values ftxt emit-ids q-share d-share))
                          (begin
                            ;; `ND-8d`: Demand-driven PSO warmup only when entering multi-wave tail decode!
                            (when (nd8-lazy-pso-warmup-required? (fp-session-memo-psos-warmed? memo) #f)
                              (epistemic-session-warmup-decode-psos! prog tenc '(1 4 8))
                              (set! (fp-session-memo-psos-warmed? memo) #t))
                            ;; Continue remaining answer tokens seamlessly with `epistemic-chat-generate-turn!`!
                            (set! (epistemic-chat-driver-cur-tok drv)
                              (if (fx> emit-n 0) (s32vector-ref rep-s32 (fx- emit-n 1)) last-tk))
                            (when (and super32-bank-opt (certified-super32-bank? super32-bank-opt)
                                       (fx> (gpu-prog-pos prog) 32))
                              (certified-super32-bank-prepare-step!
                                (:- super32-bank-opt certified-super32-bank) tenc (fx+ (gpu-prog-pos prog) 1)))
                            (let-values (((_tt tail-ids tail-ms _tnan)
                                          (%run-tail-decode-ect!
                                            memo drv (fx- max-tokens emit-n) enable-thinking? crk th-pr eos-ids
                                            ranked lifter corpus-epoch has-ple? warm-hit? emb-cnt q-toks
                                            init-emitted: emit-ids)))
                              (when (trace-jit-wave-bridge? tjb)
                                (trace-jit-bridge-flush-tail! (:- tjb trace-jit-wave-bridge)))
                              (let* ((all-ids (append emit-ids tail-ids))
                                     (ftxt    (model-session-decode-tokens->string sess all-ids)))
                                (when (pair? ranked)
                                  (nd-style-lifter-observe-turn! lifter enable-thinking? ranked ftxt))
                                (values ftxt all-ids q-share (fl+ d-share tail-ms))))))))))))))))))

(def (now-ms-exact) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(def (fp-session-memo-stats (m : fp-session-memo)) => :list
  (let ((lf (fp-session-memo-style-lifter-opt m)))
    `((live-epoch          . ,(fp-session-memo-live-epoch m))
      (query-entries       . ,(hash-length (fp-session-memo-query-ht m)))
      (focal-entries       . ,(hash-length (fp-session-memo-focal-ht m)))
      (fused-waves         . ,(fp-session-memo-fused-waves m))
      (fused-1wave-hit     . ,(fp-session-memo-fused-1wave-hit m))
      (fused-fallbacks     . ,(fp-session-memo-fused-fallbacks m))
      (cold-fpv-waves      . ,(fp-session-memo-cold-fpv-waves m))
      (cold-fpv-tree-waves . ,(fp-session-memo-cold-fpv-tree-waves m))
      (cold-fpv-1wave-hits . ,(fp-session-memo-cold-fpv-1wave-hits m))
      (cold-fpv-acc-toks   . ,(fp-session-memo-cold-fpv-acc-toks m))
      (closed-set-hits     . ,(fp-session-memo-closed-set-hits m))
      (closed-set-escapes  . ,(fp-session-memo-closed-set-escapes m))
      (memo-hits           . ,(fp-session-memo-memo-hits m))
      (memo-misses         . ,(fp-session-memo-memo-misses m))
      (drafter-seed-hits      . ,(fp-session-memo-drafter-seed-hits m))
      (cold-drafter-seeds     . ,(fp-session-memo-cold-drafter-seeds m))
      (cold-subslice-seeds    . ,(fp-session-memo-cold-subslice-seeds m))
      (embedded-novelty-skips . ,(fp-session-memo-embedded-novelty-skips m))
      (think-collapse-turns   . ,(fp-session-memo-think-collapse-turns m))
      (think-force-closes     . ,(fp-session-memo-think-force-closes m))
      (think-natural-closes   . ,(fp-session-memo-think-natural-closes m))
      (think-tokens-total     . ,(fp-session-memo-think-tokens-total m))
      (answer-tokens-total    . ,(fp-session-memo-answer-tokens-total m))
      (delta-drafter-skips    . ,(fp-session-memo-delta-drafter-skips m))
      (oopp-query-prefills    . ,(fp-session-memo-oopp-query-prefills m))
      (style-lifter           . ,(and (nd-style-lifter? lf)
                                      (nd-style-lifter-stats (:- lf nd-style-lifter)))))))
