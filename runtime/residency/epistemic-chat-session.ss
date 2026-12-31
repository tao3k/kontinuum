;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Multi-Turn Epistemic Chat Session Driver
;;; (`runtime/residency/epistemic-chat-session.ss`).
;;;
;;; Connects the complete Shannon-entropy-first serving backbone (ADR-0246) end-to-end:
;;;   1. Prefill: ADR-0120 Cross-Turn State Cartridge (`O(blast_radius)` zero-re-prefill
;;;      across live continuation & branched rollback) + `B=2048` `N=2` Async Double-Buffered
;;;      OOPP Pyramidal Super32 Mega-Waves (`models/mtl-graph/dsl.ss`).
;;;   2. Decode: `EpistemicWaveDriver.` (`R1` Hard-Certified Zero-DRAM Streaming Grammar
;;;      via `gerbil-parser` / `std/encoding/json` Schema & Template + 8K Suffix Tree +
;;;      Multi-Branch Tree Verify `is_tree=1` over OOPP Compacted KV +
;;;      `ExactBitplaneLmHeadPruner.` / `MoECertifiedSparseDriver.`).
;;;
;;; Strictly ZERO C/FFI imports, ZERO `server/` imports, ZERO `Any`, ZERO raw mutex.

(import :std/interface
        (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp current-epistemic-collapse-think-oopp-spec)
        (only-in :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store gguf-mmap-store-tensor-span)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/exact-lmhead-pruner
        :tao3k/kontinuum/runtime/wavefront/moe-certified-sparse-driver
        :tao3k/kontinuum/runtime/wavefront/expert-residency-handoff
        :tao3k/kontinuum/runtime/wavefront/gpu-weight-arena
        :tao3k/kontinuum/runtime/wavefront/q4k-gpu-weight-arena
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-for-prog pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-coal-ready? pre-wired-expert-slab-driver-set-certificate!)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate BoundedKlCert.)
        :tao3k/kontinuum/runtime/wavefront/persistent-megakernel-rewriter
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
        :tao3k/kontinuum/runtime/wavefront/prewarm-egraph-autolock
        :tao3k/kontinuum/runtime/wavefront/geometric-wave-horizon
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 oopp-prefill-enabled? current-oopp-post-chunk-hook current-oopp-post-chunk-tail-window)
        :tao3k/kontinuum/runtime/epistemic-collapse/eagle-tree-draft-engine
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
        :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-coupling
        :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-context-wave-coupling
        :tao3k/kontinuum/runtime/epistemic-collapse/canonical-quotient-verifier
        :tao3k/kontinuum/runtime/wavefront/banked-gdn-pool
        :tao3k/kontinuum/runtime/wavefront/mimo-wave-coalescer
        :tao3k/kontinuum/runtime/wavefront/device-cps-annihilation-driver
        :tao3k/kontinuum/runtime/wavefront/super32-graph-rewriter
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-tree-governor-b1-bytes)
        :tao3k/kontinuum/runtime/residency/cross-turn-cartridge
        :tao3k/kontinuum/runtime/residency/epistemic-session-warmup
        :tao3k/kontinuum/runtime/residency/epistemic-full-kv-prefill
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/registry
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/grammar-frontends
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-wy-fold
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-decode-hook
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-mcone-engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
        :tao3k/kontinuum/runtime/residency/epistemic-chat-session-core
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  (struct-out epistemic-chat-driver)
  make-model-session-bpe-codec
  open-epistemic-chat-driver
  epistemic-chat-reset!
  epistemic-chat-attach-json-schema!
  epistemic-chat-attach-json-template!
  epistemic-chat-attach-antlr4!
  epistemic-chat-clear-grammar!
  epistemic-chat-set-verify-mode!
  epistemic-chat-export-trace-gossip
  epistemic-chat-admit-trace-gossip!
  epistemic-chat-attach-thought-transducer!
  epistemic-chat-clear-thought-transducer!
  epistemic-chat-begin-turn-tokens!
  epistemic-chat-begin-turn!
  epistemic-chat-append-user-turn!
  epistemic-chat-generate-turn!
  epistemic-chat-invalidate-after-mcone!
  epistemic-chat-execute-mcone-turn!
  epistemic-chat-release-mimo-pool!
  epistemic-chat-stats
  make-mtp-sub-ms-draft-slot
  EpistemicChatSession.)

;; Begin a multi-turn inference step from pre-encoded prompt token IDs `pids` (list or s32vector).
;; Automatically executes `O(blast_radius)` prefix reuse via `CrossTurnCartridgeManager.` +
;; `N=2` async OOPP Mega-Wave delta prefill, captures a turn-boundary checkpoint, and seeds
;; the 8K Suffix Tree & Multi-Branch Trigram/Bigram draft pool.
;; Returns `(values plan pf-ms)`.
(def (epistemic-chat-begin-turn-tokens! (drv : epistemic-chat-driver) pids)
  (using (d drv :- epistemic-chat-driver)
    (let* ((s32  (if (s32vector? pids) pids (%list->s32 pids)))
           (n    (s32vector-length s32))
           (n-pf (fxmax 0 (fx- n 1)))
           (t0   (%now-ms)))
      (when (fx<= n 0) (error "epistemic-chat-begin-turn-tokens!: empty prompt"))
      ;; Any lazy terminal R1 span is folded directly into this turn's delta prefill!
      (pb-session-discard-pending-r1! d.wave-sess)
      (pb-session-flush! d.wave-sess #t)
      (let* ((prog   (model-session-graph d.sess))
             (tenc   (jacobi-device-driver-tenc d.jdrv))
             (plan   (cross-turn-plan-prefill d.cartridge s32 n-pf))
             (act    (cross-turn-prefill-plan-action plan))
             (eff-st (epistemic-prefill-resolve-start!
                       prog d.c4-stack d.cartridge plan
                       (lambda () (model-session-reset! d.sess))))
             (del-n  (fx- n-pf eff-st))
             (exact? (eq? (epistemic-prefill-select-mode d.c4-stack) 'exact-linear-chunked)))
        (when (fx= eff-st 0)
          (cross-turn-set-trajectory! d.cartridge '#s32() 0)
          (c4-rewriter-stack-on-turn-reset! d.c4-stack)
          (when d.dflash-engine (dflash-engine-reset! d.dflash-engine)))
        (when (and (eq? act 'cartridge-restore) (fx> eff-st 0) d.dflash-engine)
          (dflash-engine-rollback-ctx! d.dflash-engine eff-st))
        (let ((async-seed? (and (fx> del-n 0) (or (not d.drafter-seeded?) (fx= eff-st 0)))))
          ;; `PO-1`: overlap CPU corpus seeding (`jacobi` | `suffix` | `mb-pool`) on
          ;; Chase-Lev `WSDeque` Actors WITH Metal GPU prefill (`0.00 ms` TTFT tax!).
          (when async-seed?
            (mb-pool-reset! (epistemic-wave-session-mb-pool d.wave-sess))
            (suffix-drafter-reset! (epistemic-wave-session-suffix-drv d.wave-sess))
            (pb-session-seed-tokens-async! d.wave-sess s32))
          (when (fx> del-n 0)
            (let* ((eagle-on?  (and d.eagle-engine (eagle-tree-draft-engine-has-weights? d.eagle-engine)))
                   (dflash-on? (and d.dflash-engine (dflash-block-engine-has-weights? d.dflash-engine)))
                   (df-tail-st (if dflash-on? (fxmax eff-st (fx- n-pf (fxmax 64 (fx- (dflash-block-engine-max-ctx d.dflash-engine) 256)))) n-pf))
                   (ground-df! (lambda (pos c)
                                 (when (and dflash-on? (fx> (fx+ pos c) df-tail-st))
                                   (let* ((r0 (fxmax 0 (fx- df-tail-st pos))) (gn (fx- c r0)))
                                     (when (fx> gn 0) (dflash-engine-ground-context-rows! d.dflash-engine #f gn r0)))))))
              (when eagle-on? (eagle-engine-update-frspec-context! d.eagle-engine s32))
              (if exact?
                (epistemic-prefill-exact-linear-delta! prog tenc s32 eff-st del-n
                  on-chunk: (and (or eagle-on? dflash-on?)
                                 (lambda (pos c first?)
                                   (when eagle-on?
                                     (let ((ps (make-s32vector (fx+ c 1) 0)))
                                       (do ((i 0 (fx+ i 1))) ((fx> i c)) (s32vector-set! ps i (s32vector-ref s32 (fx+ pos i))))
                                       (eagle-engine-commit-prefill! d.eagle-engine ps (and (fx= eff-st 0) first?))))
                                   (ground-df! pos c))))
                (if eagle-on?
                  (let lp ((cs (plan-optimal-prefill-chunks del-n (if dflash-on? 512 2048))) (pos eff-st) (first? #t))
                    (when (pair? cs)
                      (let* ((c (:- (car cs) :fixnum)) (dv (make-s32vector c 0)) (ps (make-s32vector (fx+ c 1) 0)))
                        (do ((i 0 (fx+ i 1))) ((fx>= i c)) (let ((tk (s32vector-ref s32 (fx+ pos i)))) (s32vector-set! dv i tk) (s32vector-set! ps i tk)))
                        (s32vector-set! ps c (s32vector-ref s32 (fx+ pos c)))
                        (model-session-prefill-delta! d.sess dv n-pf)
                        (eagle-engine-commit-prefill! d.eagle-engine ps (and (fx= eff-st 0) first?))
                        (ground-df! pos c) (lp (cdr cs) (fx+ pos c) #f))))
                  (let ((delta-v (make-s32vector del-n 0)))
                    (do ((i 0 (fx+ i 1))) ((fx>= i del-n)) (s32vector-set! delta-v i (s32vector-ref s32 (fx+ eff-st i))))
                    (if dflash-on?
                      (let* ((df d.dflash-engine)
                             (bw (fxmax 64 (fx- (dflash-block-engine-max-ctx df) (dflash-block-engine-block-size df))))
                             (dw (dflash-effective-post-chunk-window (and (oopp-prefill-enabled?) #t) bw 256))
                             (dh (lambda (_p c0 cb tot) (dflash-engine-on-prefill-chunk! df c0 cb tot) (void))))
                        (parameterize ((current-oopp-post-chunk-hook dh) (current-oopp-post-chunk-tail-window dw))
                          (model-session-prefill-delta! d.sess delta-v n-pf))
                        (dflash-engine-sync-turn-prefill! df eff-st))
                      (model-session-prefill-delta! d.sess delta-v n-pf))))))
            (cross-turn-record-committed-span! d.cartridge s32 eff-st del-n)
            (when (fx> del-n 0) (c4-rewriter-stack-sync-hologram-after-prefill! d.c4-stack tenc) (epistemic-session-sync-mtp-after-prefill! d.sess s32 eff-st del-n))
            (when (and exact? (fx= eff-st 0) (fx>= n-pf 256)) (cross-turn-capture-checkpoint! d.cartridge (s32vector-ref s32 n-pf)))
            (when (fx= eff-st 0) (epistemic-session-warmup-decode-psos! prog tenc '(1 2 4 8 16))))
          (let ((seed-tok (s32vector-ref s32 n-pf)))
            (set! d.cur-tok seed-tok) (set! d.turn-seq (fx+ d.turn-seq 1)) (set! d.last-plan plan)
            (set! d.tape-ids (let lp ((i 0) (acc '())) (if (fx>= i n) (reverse acc) (lp (fx+ i 1) (cons (s32vector-ref s32 i) acc)))))
            (cross-turn-record-prefill-stats! d.cartridge plan)
            (let ((ora (epistemic-wave-session-grammar-opt d.wave-sess))) (when ora (StructuralGrammarOracleIface-reset-oracle! ora)))
            (when (and d.eagle-engine (fx<= del-n 0)) (eagle-engine-update-frspec-context! d.eagle-engine s32))
            (cond
              (async-seed? (pb-session-await-seed! d.wave-sess) (set! d.drafter-seeded? #t))
              ((or (not d.drafter-seeded?) (fx= eff-st 0))
               (mb-pool-reset! (epistemic-wave-session-mb-pool d.wave-sess))
               (suffix-drafter-reset! (epistemic-wave-session-suffix-drv d.wave-sess))
               (pb-session-seed-tokens! d.wave-sess s32) (set! d.drafter-seeded? #t))
              (else (pb-session-seed-delta-tokens! d.wave-sess s32 eff-st)))
            (let ((pf-ms (flmax 0.001 (fl- (%now-ms) t0))))
              (set! d.total-pf-ms (fl+ d.total-pf-ms pf-ms))
              (values plan pf-ms))))))))

(def (%list-index-subseq (hay : :list) (ndl : :list))
  (let ((hlen (length hay)) (nlen (length ndl)))
    (if (or (fx= nlen 0) (fx> nlen hlen))
      #f
      (let lp ((cur hay) (idx 0))
        (cond
          ((fx> (fx+ idx nlen) hlen) #f)
          ((let eq-lp ((a cur) (b ndl))
             (cond
               ((null? b) #t)
               ((fx= (:- (car a) :fixnum) (:- (car b) :fixnum)) (eq-lp (cdr a) (cdr b)))
               (else #f)))
           idx)
          (else (lp (cdr cur) (fx+ idx 1))))))))

(def (%list-slice (xs : :list) (lo : :fixnum) (hi : :fixnum)) => :list
  (let lp ((cur xs) (i 0) (acc '()))
    (cond
      ((or (null? cur) (fx>= i hi)) (reverse acc))
      ((fx>= i lo) (lp (cdr cur) (fx+ i 1) (cons (car cur) acc)))
      (else (lp (cdr cur) (fx+ i 1) acc)))))

;; Probe exact model-specific turn-boundary framing ONCE via sentinel markers
;; (zero hardcoded special token IDs; works identically on Qwen, Gemma, Llama, etc.).
(def (%ensure-turn-framing! (d : epistemic-chat-driver) (enable-thinking? : :boolean))
  (let ((hit (and d.framing-cache
                  (eq? (car d.framing-cache) enable-thinking?)
                  (cdr d.framing-cache))))
    (or hit
        (let* ((s1   "KONTINUUM_ASST_SENTINEL_A")
               (s2   "KONTINUUM_USER_SENTINEL_B")
               (wire (string-append "\x01;user\x02;hi\x01;assistant\x02;" s1 "\x01;user\x02;" s2))
               (full (model-session-encode-chat-tokens d.sess wire enable-thinking?))
               (t1   (model-session-encode-text d.sess s1))
               (t2   (model-session-encode-text d.sess s2))
               (i1   (%list-index-subseq full t1))
               (i2   (%list-index-subseq full t2)))
          (if (and i1 i2 (fx> i2 (fx+ i1 (length t1))))
            (let* ((mid  (%list-slice full (fx+ i1 (length t1)) i2))
                   (tail (%list-slice full (fx+ i2 (length t2)) (length full)))
                   (fr   (cons mid tail)))
              (set! d.framing-cache (cons enable-thinking? fr))
              fr)
            #f)))))

;; Append a new user turn directly onto the exact GPU-committed Token-Tape!
;; Eliminates cross-turn BPE boundary re-tokenization drift -> 100% `'live-continue`!
(def (epistemic-chat-append-user-turn! (drv : epistemic-chat-driver)
                                       (user-text : :string)
                                       (enable-thinking? : :boolean := #f))
  (using (d drv :- epistemic-chat-driver)
    (if (null? d.tape-ids)
      (epistemic-chat-begin-turn! d (string-append "\x01;user\x02;" user-text) enable-thinking?)
      (let ((fr (%ensure-turn-framing! d enable-thinking?)))
        (if (not fr)
          (epistemic-chat-begin-turn! d (string-append "\x01;user\x02;" user-text) enable-thinking?)
          (let* ((mid   (car fr))
                 (tail  (cdr fr))
                 (utoks (model-session-encode-text d.sess user-text))
                 (next  (append d.tape-ids mid utoks tail)))
            (epistemic-chat-begin-turn-tokens! d next)))))))

(def (epistemic-chat-begin-turn! (drv : epistemic-chat-driver)
                                 (turns-wire : :string)
                                 (enable-thinking? : :boolean := #f))
  (using (d drv :- epistemic-chat-driver)
    (let ((pids (model-session-encode-chat-tokens d.sess turns-wire enable-thinking?)))
      (epistemic-chat-begin-turn-tokens! d pids))))

(def (%sync-injected-tokens! (d : epistemic-chat-driver) (itoks : :list)) => :fixnum
  (let ((in-n (length itoks)))
    (when (fx> in-n 0)
      (let ((sync-v (make-s32vector in-n 0)))
        (s32vector-set! sync-v 0 d.cur-tok)
        (let flp ((xs itoks) (j 1))
          (when (and (pair? xs) (fx< j in-n))
            (s32vector-set! sync-v j (:- (car xs) :fixnum))
            (flp (cdr xs) (fx+ j 1))))
        (gpu-prog-sync-forced-span! (model-session-graph d.sess) (jacobi-device-driver-tenc d.jdrv) sync-v in-n 0)
        (cross-turn-record-committed-span! d.cartridge sync-v 0 in-n))
      (set! d.cur-tok (:- (list-ref itoks (fx- in-n 1)) :fixnum)))
    in-n))

(def (%finish-turn! (d : epistemic-chat-driver) (emitted : :list) (n-em : :fixnum)
                    (t0 : :flonum) (nan-c : :fixnum) (commit-tape? : :boolean))
  (let* ((ids (reverse emitted))
         (ms  (flmax 0.001 (fl- (%now-ms) t0)))
         (txt (model-session-decode-tokens->string d.sess ids)))
    (when commit-tape? (set! d.tape-ids (append d.tape-ids ids)))
    (set! d.total-dec-ms (fl+ d.total-dec-ms ms))
    (set! d.total-dec-toks (fx+ d.total-dec-toks n-em))
    (when commit-tape? (cross-turn-capture-checkpoint! d.cartridge d.cur-tok) (epistemic-session-quiescent-promote-turn-end! (model-session-graph d.sess)))
    (values txt ids ms nan-c)))

(def (epistemic-chat-generate-turn! (drv : epistemic-chat-driver)
                                    (max-tokens : :fixnum := 128))
  (using (d drv :- epistemic-chat-driver)
    (let* ((raw-eos (model-session-eos-ids d.sess))
           (vocab-n (model-session-vocab-size d.sess))
           ;; Guard against GGUF metadata mis-tagging printable `"` (token 1 in Qwen3.5 BPE) as EOS.
           (eos-ids (let lp ((xs raw-eos) (acc '()))
                      (if (null? xs) (reverse acc)
                          (let* ((id (car xs))
                                 (tx (if (and (fx>= id 0) (fx< id vocab-n))
                                       (model-session-decode-tokens->string d.sess (list id))
                                       "")))
                            (lp (cdr xs) (if (string=? tx "\"") acc (cons id acc)))))))
           (graw    (and (epistemic-wave-session-grammar-hard-r1? d.wave-sess)
                         (epistemic-wave-session-grammar-raw-opt d.wave-sess)))
           (acc     d.out-acc-buf)
           (ctmp    d.commit-tmp)
           (tr      (and (epistemic-decode-transducer? d.thought-tr)
                         (:- d.thought-tr epistemic-decode-transducer)))
           (t0      (%now-ms))
           (init-em '())
           (init-n  0))
      (when (trace-jit-wave-bridge? d.trace-jit)
        (trace-jit-bridge-set-eos-ids! (:- d.trace-jit trace-jit-wave-bridge) eos-ids))
      ;; Opt-in RFC-0004 Turn-Start Warm Capsule L0 Intercept (`0` `<think>` waves on hit!)
      (when tr
        (let* ((dir  (epistemic-decode-transducer-begin-turn! tr))
               (act  (epistemic-decode-step-directive-action dir))
               (inj  (epistemic-decode-step-directive-inject-text dir)))
          (set! d.thought-reclaim (epistemic-decode-step-directive-reclaimed-kv-tokens dir))
          (set-prefill-post-softcap-mu2!
            (thought-ternary-cut-state-emuu-logmass-mu2 (epistemic-decode-transducer-ternary-cut tr)))
          (when (and (eq? act 'warm-capsule-bypass-think) (fx> (string-length inj) 0))
            (set! d.thought-bypass (fx+ d.thought-bypass 1))
            (let* ((itoks (model-session-encode-text d.sess inj))
                   (in-n  (%sync-injected-tokens! d itoks)))
              (when (fx> in-n 0)
                (set! init-em (reverse itoks))
                (set! init-n in-n))))))
      (let lp ((emitted init-em) (n-em init-n) (nan-c 0) (tr-closed? (and tr (epistemic-decode-transducer-closed? tr))))
        (if (or (fx>= n-em max-tokens)
                (and graw (fx> n-em 0) (lr-structural-oracle-accepted? graw)))
          (%finish-turn! d emitted n-em t0 nan-c #t)
          (let* ((rem (fx- max-tokens n-em))
                 (cur d.cur-tok))
            (when (super32-layer-bank? d.super32-bank)
              (let ((pos (gpu-prog-pos (model-session-graph d.sess)))
                    (sb  (:- d.super32-bank super32-layer-bank)))
                (when (and (fx>= pos 1024) (super32-layer-bank-has-admissible-layer? sb pos))
                  (super32-layer-bank-prepare-wave! sb pos 1 tenc: (jacobi-device-driver-tenc d.jdrv)))))
            (let-values (((n-acc nanf reg) (pb-session-step! d.wave-sess cur acc rem)))
              (if (or (fx<= n-acc 0) (fx> nanf 0))
                (%finish-turn! d emitted n-em t0 (fx+ nan-c (fxmax 1 nanf)) #f)
                (begin
                  ;; Record GPU-committed tokens into `cross-turn-cartridge-manager` so
                  ;; `|live-toks| == gpu-prog-pos` (lazy terminal R1 defers GPU sync to Turn k+1!).
                  (unless (eq? reg 'r1-forced-lazy)
                    (s32vector-set! ctmp 0 cur)
                    (do ((i 0 (fx+ i 1))) ((fx>= i (fx- n-acc 1)))
                      (s32vector-set! ctmp (fx+ i 1) (s32vector-ref acc i)))
                    (cross-turn-record-committed-span! d.cartridge ctmp 0 n-acc))
                  (set! d.cur-tok (s32vector-ref acc (fx- n-acc 1)))
                  (when (procedure? d.wave-entropy-hook) (d.wave-entropy-hook 1))
                  ;; Scan `acc[0..n-acc-1]` for EOS, and optionally drive RFC-0004 `Thought-Graph-AST`
                  ;; O(1) clause-boundary transducer (`force-close-think-r1-hard` -> inject `</think>\n\n`!).
                  (let scan ((i 0) (em emitted) (cnt n-em) (chunk-ids '()))
                    (if (fx>= i n-acc)
                      (if (and tr (not tr-closed?) (pair? chunk-ids))
                        (let* ((cstr (model-session-decode-tokens->string d.sess (reverse chunk-ids)))
                               (dir  (epistemic-decode-transducer-step! tr cstr))
                               (act  (epistemic-decode-step-directive-action dir))
                               (inj  (epistemic-decode-step-directive-inject-text dir)))
                          (set! d.thought-reclaim (epistemic-decode-step-directive-reclaimed-kv-tokens dir))
                          (set-prefill-post-softcap-mu2!
                            (thought-ternary-cut-state-emuu-logmass-mu2 (epistemic-decode-transducer-ternary-cut tr)))
                          (if (and (eq? act 'force-close-think-r1-hard) (fx> (string-length inj) 0))
                            (let* ((itoks (model-session-encode-text d.sess inj))
                                   (in-n  (%sync-injected-tokens! d itoks)))
                              (set! d.thought-cuts (fx+ d.thought-cuts 1))
                              (if (fx<= in-n 0)
                                (lp em cnt nan-c #t)
                                (lp (append (reverse itoks) em) (fx+ cnt in-n) nan-c #t)))
                            (lp em cnt nan-c (epistemic-decode-transducer-closed? tr))))
                        (lp em cnt nan-c tr-closed?))
                      (let ((tk (s32vector-ref acc i)))
                        (if (memv tk eos-ids)
                          (%finish-turn! d em cnt t0 nan-c #t)
                          (scan (fx+ i 1) (cons tk em) (fx+ cnt 1) (cons tk chunk-ids)))))))))))))))

;; SSOT Cross-Turn M-Cone (`is_tree = 2`) Boundary Barrier
;; (`ContextDepthFederationAndMconeIsolation.lean` Theorems 10..11 & `[RED-NEG 64..65]`):
;; flushes & resets ONLY `TraceJit`'s rolling ring (preserving 100% of learned L2
;; cartridges!), clears stale linear KV `live-trajectory` and `tape-ids`, and marks
;; drafters unseeded so Turn `t + 1` never reuses M-Cone-mutated GPU KV state.
(def (epistemic-chat-invalidate-after-mcone! (drv : epistemic-chat-driver)) => :void
  (using (d drv :- epistemic-chat-driver)
    (cross-turn-set-trajectory! d.cartridge '#s32() 0)
    (c4-rewriter-stack-on-turn-reset! d.c4-stack)
    (when (trace-jit-wave-bridge? d.trace-jit)
      (trace-jit-bridge-reset-context! (:- d.trace-jit trace-jit-wave-bridge)))
    (set! d.drafter-seeded? #f)
    (set! d.tape-ids '()))
  (void))

;; Execute a SINGLE (`K = 1`) user request whose `Thought-Graph-AST` decomposes into `W >= 1`
;; pairwise-disjoint causal cones concurrently on live GPU silicon (`RFC-0004` + `RFC-0005` + Thm 38).
(def (epistemic-chat-execute-mcone-turn!
       (drv : epistemic-chat-driver) shared-prompt (subgoal-stems : :list)
       max-gen-per-hole: (max-gen-per-hole : :fixnum := 48)
       max-lanes:        (max-lanes : :fixnum := 0)
       spec-opt:         (spec-opt #f)) => thought-mcone-report
  (using (d drv :- epistemic-chat-driver)
    (pb-session-discard-pending-r1! d.wave-sess)
    (pb-session-flush! d.wave-sess #t)
    (let* ((prog    (model-session-graph d.sess))
           (tenc    (jacobi-device-driver-tenc d.jdrv))
           (vocab-n (model-session-vocab-size d.sess))
           (eos-ids (filter (lambda (id)
                              (not (and (fx>= id 0) (fx< id vocab-n)
                                        (string=? (model-session-decode-tokens->string d.sess (list id)) "\""))))
                            (model-session-eos-ids d.sess)))
           (prefix  (if (string? shared-prompt) (model-session-encode-text d.sess shared-prompt) shared-prompt))
           (stems   (map (lambda (pr)
                           (cons (:- (car pr) :symbol)
                                 (if (string? (cdr pr)) (model-session-encode-text d.sess (cdr pr)) (cdr pr))))
                         subgoal-stems))
           (b1-b    (entropy-tree-governor-b1-bytes (epistemic-wave-session-entropy-gov d.wave-sess)))
           (live-p  (let-values (((lp _k) (epistemic-resolve-mcone-prefix! prog d.cartridge prefix))) lp))
           (rep     (dynamic-wind
                      void
                      (lambda ()
                        (execute-mcone-single-request!
                          prog tenc prefix stems (lambda (toks) (model-session-decode-tokens->string d.sess toks))
                          spec-opt: spec-opt max-gen-per-hole: max-gen-per-hole
                          max-lanes: max-lanes eos-ids: eos-ids b1-bytes: b1-b
                          reuse-live-prefix-pos: live-p pending-dirty?: #f
                          on-wave-complete: (and (procedure? d.wave-entropy-hook) (lambda (_w ek _wg) (d.wave-entropy-hook ek)))
                          gdn-pool-opt: d.mimo-gdn-pool))
                      (lambda () (epistemic-chat-invalidate-after-mcone! d)))))
      (set! d.turn-seq (fx+ d.turn-seq 1))
      (set! d.total-dec-ms (fl+ d.total-dec-ms (thought-mcone-report-decode-ms rep)))
      (set! d.total-dec-toks (fx+ d.total-dec-toks (thought-mcone-report-total-tokens rep)))
      rep)))

(def (epistemic-chat-stats (drv : epistemic-chat-driver)) => :list
  (using (d drv :- epistemic-chat-driver)
      (let* ((cs    (cross-turn-cartridge-stats d.cartridge))
             (ws    (pb-session-stats d.wave-sess))
             (es    (cdr (assq 'entropy ws)))
             (ltoks (cdr (assq 'logical-prompt-toks cs))))
        `((turns . ,d.turn-seq) (total-prefill-ms . ,d.total-pf-ms)
          (eff-prefill-tok-s . ,(fl/ (fl* (exact->inexact ltoks) 1000.0) (flmax 0.001 d.total-pf-ms)))
          (total-decode-ms . ,d.total-dec-ms) (total-decode-toks . ,d.total-dec-toks)
          (eff-decode-tok-s . ,(fl/ (fl* (exact->inexact d.total-dec-toks) 1000.0) (flmax 0.001 d.total-dec-ms)))
          (bpat-gb . ,(cdr (assq 'bpat-gb es))) (bpat-reduction-x . ,(cdr (assq 'bpat-reduction-x es)))
          (c4-stack . ,(c4-rewriter-stack-active-layers d.c4-stack))
          (pvm . ,(and (persistent-megakernel-bank? d.pvm-bank) (persistent-megakernel-bank-stats (:- d.pvm-bank persistent-megakernel-bank))))
          (pvm-autolock . ,d.pvm-autolock)
          (super32 . ,(and (super32-layer-bank? d.super32-bank) (super32-layer-bank-stats (:- d.super32-bank super32-layer-bank))))
          (eagle . ,(and d.eagle-engine (eagle-engine-stats d.eagle-engine)))
          (dflash . ,(and d.dflash-engine (dflash-engine-stats d.dflash-engine)))
          (trace-jit . ,(and (trace-jit-wave-bridge? d.trace-jit) (trace-jit-bridge-stats (:- d.trace-jit trace-jit-wave-bridge))))
          (quotient . ,(and (canonical-quotient-session? d.quotient-sess) (quotient-session-stats (:- d.quotient-sess canonical-quotient-session))))
          (mimo-gdn-pool . ,(and (banked-gdn-pool? d.mimo-gdn-pool) (banked-gdn-pool-stats (:- d.mimo-gdn-pool banked-gdn-pool))))
          (thought-graph . ((attached? . ,(and (epistemic-decode-transducer? d.thought-tr) #t)) (warm-bypasses . ,d.thought-bypass) (short-circuits . ,d.thought-cuts) (reclaimed-kv-toks . ,d.thought-reclaim) (post-softcap-mu2 . ,(prefill-post-softcap-mu2))))
          (cartridge . ,cs) (wave . ,ws)))))

(.def (EpistemicChatSession. self [AlgorithmEngineBase.])
  feature-name:        'decode-epistemic-multiturn-chat-session
  implementation-name: 'cross-turn-cartridge-oopp-r1-tree-chat-session
  zero-ulp-exact?:     #t
  open:                open-epistemic-chat-driver
  begin-turn!:         epistemic-chat-begin-turn!
  generate-turn!:      epistemic-chat-generate-turn!
  execute-mcone-turn!: epistemic-chat-execute-mcone-turn!
  stats:               epistemic-chat-stats)
