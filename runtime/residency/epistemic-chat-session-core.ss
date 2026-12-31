;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core Driver State, Setup, Grammar/Transducer Attachment, & Gossip Helpers
;;; for `epistemic-chat-session.ss` (`runtime/residency/epistemic-chat-session-core.ss`).
;;;
;;; Extracted per Vyzo `26.02` modularization. ZERO C/FFI, ZERO `server/` imports, ZERO raw mutex.

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
                 current-epistemic-collapse-think-oopp-spec)
        (only-in :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store gguf-mmap-store-tensor-span)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/exact-lmhead-pruner
        :tao3k/kontinuum/runtime/wavefront/moe-certified-sparse-driver
        :tao3k/kontinuum/runtime/wavefront/gpu-weight-arena
        :tao3k/kontinuum/runtime/wavefront/q4k-gpu-weight-arena
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-for-prog pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-coal-ready? pre-wired-expert-slab-driver-set-certificate!)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate BoundedKlCert.)
        :tao3k/kontinuum/runtime/wavefront/persistent-megakernel-rewriter
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
        :tao3k/kontinuum/runtime/wavefront/prewarm-egraph-autolock
        :tao3k/kontinuum/runtime/epistemic-collapse/eagle-tree-draft-engine
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
        :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-coupling
        :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-context-wave-coupling
        :tao3k/kontinuum/runtime/epistemic-collapse/canonical-quotient-verifier
        :tao3k/kontinuum/runtime/wavefront/banked-gdn-pool
        :tao3k/kontinuum/runtime/wavefront/mimo-wave-coalescer
        :tao3k/kontinuum/runtime/wavefront/device-cps-annihilation-driver
        :tao3k/kontinuum/runtime/wavefront/super32-graph-rewriter
        :tao3k/kontinuum/runtime/residency/cross-turn-cartridge
        :tao3k/kontinuum/runtime/residency/epistemic-session-warmup
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/registry
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/grammar-frontends
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  %now-ms
  %list->s32
  (struct-out epistemic-chat-driver)
  make-model-session-bpe-codec
  make-mtp-sub-ms-draft-slot
  open-epistemic-chat-driver
  epistemic-chat-release-mimo-pool!
  epistemic-chat-reset!
  epistemic-chat-attach-thought-transducer!
  epistemic-chat-clear-thought-transducer!
  epistemic-chat-clear-grammar!
  epistemic-chat-set-verify-mode!
  epistemic-chat-export-trace-gossip
  epistemic-chat-admit-trace-gossip!
  epistemic-chat-attach-json-schema!
  epistemic-chat-attach-json-template!
  epistemic-chat-attach-antlr4!)

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(def (%list->s32 xs) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((cur xs) (i 0))
      (when (fx< i n)
        (s32vector-set! v i (:- (car cur) :fixnum))
        (lp (cdr cur) (fx+ i 1))))
    v))

;; Build a real `BpeCodecIface` backed directly by `model-session`'s GGUF tokenizer.
(def (make-model-session-bpe-codec sess)
  (make-closure-bpe-codec-iface
    (lambda (text) (model-session-encode-text sess text))
    (lambda (toks) (model-session-decode-tokens->string sess toks))))

(defstruct epistemic-chat-driver
  (sess
   (cartridge       : cross-turn-cartridge-manager)
   (jdrv            : jacobi-device-driver)
   (wave-sess       : epistemic-wave-session)
   (grammar-reg     : :t)
   (bpe-codec       : :t)
   (q4gpu-arena     : :t)
   (c4-stack        : c4-rewriter-stack)
   (pvm-bank        : :t)
   (pvm-autolock    : :t)
   (super32-bank    : :t)
   (eagle-engine    : :t)
   (dflash-engine   : :t)
   (trace-jit       : :t)
   (quotient-sess   : :t)
   (mimo-gdn-pool   : :t)
   (thought-tr      : :t)
   (thought-bypass  : :fixnum)
   (thought-cuts    : :fixnum)
   (thought-reclaim : :fixnum)
   (cur-tok         : :fixnum)
   (turn-seq        : :fixnum)
   (last-plan       : :t)
   (out-acc-buf     : :s32vector)
   (commit-tmp      : :s32vector)
   (tape-ids        : :list)
   (framing-cache   : :t)
   (drafter-seeded? : :boolean)
   (total-pf-ms       : :flonum)
   (total-dec-ms      : :flonum)
   (total-dec-toks    : :fixnum)
   (wave-entropy-hook : :t))
  transparent: #t
  final: #t)

(def (make-mtp-sub-ms-draft-slot sess)
  (let ((draft-fn (model-session-mtp-draft-fn sess)))
    (and draft-fn (epistemic-session-mtp-roi-admissible? (model-session-graph sess))
         (make-closure-sub-ms-draft-slot-iface
           (lambda (anchor-tok out-toks max-j)
             (let ((xs (draft-fn anchor-tok max-j)))
               (let lp ((cur xs) (i 0))
                 (if (or (null? cur) (fx>= i max-j))
                   i
                   (begin
                     (s32vector-set! out-toks i (:- (car cur) :fixnum))
                     (lp (cdr cur) (fx+ i 1)))))))
           (lambda (committed-toks n-acc)
             (when (fx> n-acc 0)
               (let ((tok-list (let lp ((i (fx- n-acc 1)) (acc '()))
                                 (if (fx< i 0) acc
                                   (lp (fx- i 1) (cons (s32vector-ref committed-toks i) acc))))))
                 (model-session-mtp-advance! sess n-acc (fxmax 0 (fx- n-acc 1)) tok-list))))
           (lambda () (void))))))

(def (open-epistemic-chat-driver sess
                                 slot-cap:        (slot-cap : :fixnum := 8)
                                 enable-pruner?:  (enable-pruner? : :boolean := #t)
                                 enable-moe-sp?:  (enable-moe-sp? : :boolean := #f)
                                 moe-active-k:    (moe-active-k : :fixnum := 6)
                                 enable-q4gpu?:   (enable-q4gpu? 'auto)
                                 enable-pvm?:     (enable-pvm? #f)
                                 pvm-k-res:       (pvm-k-res : :fixnum := +persistent-vm-default-k-res+)
                                 enable-super32?: (enable-super32? : :boolean := #f)
                                 keg3-path:       (keg3-path #f)
                                 dflash-path:     (dflash-path #f)
                                 dflash-block:    (dflash-block : :fixnum := 0)
                                 max-frspec-k:    (max-frspec-k : :fixnum := +eagle-frspec-default-k+)
                                 sub-ms-slot:     (sub-ms-slot #f)
                                 verify-mode:     (verify-mode : :symbol := 'strict-bit-zero-ulp)
                                 quotient-policy: (quotient-policy : :symbol := 'whitespace-punct)
                                 quotient-opt:    (quotient-opt #f)
                                 enable-trace-jit?: (enable-trace-jit? : :boolean := #t)
                                 trace-jit-opt:   (trace-jit-opt #f))
  => epistemic-chat-driver
  (let* ((g      (model-session-graph sess))
         (_topo  (when g (gpu-prog-has-recurrent? g)))
         (tenc   (make-metal-tape-encoder g))
         (use-q4 (c4-q4gpu-session-admissible? g tenc enable-q4gpu?))
         (c4stk  (create-c4-rewriter-stack))
         (_ssf   (c4-rewriter-stack-attach-superstage! c4stk tenc))
         (q4ar   (and use-q4 (q4gpu-arena-create g)))
         (_q4rw  (when q4ar (c4-rewriter-stack-set-q4gpu! c4stk tenc q4ar mode: 'pareto-f32 min-b: 1 max-b: 64)))
         (q4kar  (and (not q4ar) (c4-q4kgpu-session-admissible? g tenc enable-q4gpu?) (q4kgpu-arena-create g)))
         (_q4krw (when q4kar (c4-rewriter-stack-set-q4kgpu! c4stk tenc q4kar min-b: 1 max-b: 64)))
         (pvm-b  (and enable-pvm?
                      (persistent-megakernel-bank-create!
                        g k-res: pvm-k-res
                        profile: (if (eq? enable-pvm? 'direct-proj) 'direct-proj 'full-pvm)
                        q4gpu-arena: q4ar)))
         (pvm-al (cond
                   ((and (eq? enable-pvm? 'autotune) (persistent-megakernel-bank? pvm-b))
                    (let* ((raw-res (c4-rewriter-stack-with-pvm-suspended
                                      c4stk tenc
                                      (lambda ()
                                        (persistent-megakernel-autotune!
                                          g tenc (:- pvm-b persistent-megakernel-bank)
                                          lock-winner?: #f))))
                           (wprof   (let ((p (assq 'winner-profile raw-res))) (and p (cdr p))))
                           (wtg     (cdr (assq 'winner-tg-threads raw-res)))
                           (wk      (cdr (assq 'winner-k-res raw-res))))
                      (if (fixnum? wk)
                        (begin
                          (when (symbol? wprof)
                            (persistent-megakernel-bank-set-profile!
                              (:- pvm-b persistent-megakernel-bank) wprof))
                          (when (fixnum? wtg)
                            (persistent-megakernel-bank-set-q4gpu-tg-threads!
                              (:- pvm-b persistent-megakernel-bank) wtg))
                          (persistent-megakernel-bank-set-k-res!
                            (:- pvm-b persistent-megakernel-bank) wk)
                          (persistent-megakernel-bank-reset-stats!
                            (:- pvm-b persistent-megakernel-bank))
                          (c4-rewriter-stack-set-pvm! c4stk tenc pvm-b)
                          (map (lambda (kv)
                                 (cond ((eq? (car kv) 'locked?) '(locked? . #t))
                                       ((eq? (car kv) 'reason)  '(reason . locked-fastest-zero-ulp))
                                       (else kv)))
                               raw-res))
                        raw-res)))
                   ((and enable-pvm? (persistent-megakernel-bank? pvm-b))
                    (c4-rewriter-stack-set-pvm! c4stk tenc pvm-b)
                    #f)
                   (else #f)))
         (s32bk  (and enable-super32?
                      (let* ((sdrv (device-gqa-super32-create! g))
                             (bank (super32-layer-bank-discover! g sdrv)))
                        (c4-rewriter-stack-set-super32! c4stk tenc bank)
                        bank)))
         (_warm  (epistemic-session-warmup-decode-psos! g tenc))
         (pool   (model-session-attach-gdn-pool! sess slot-cap))
         (cart   (create-cross-turn-cartridge-manager g slot-cap: slot-cap pool: pool))
         (prn    (and enable-pruner? (exact-lmhead-pruner-create g #t)))
         (_wprn  (when prn (exact-lmhead-pruner-warmup-psos! prn)))
         (_wgpu  (epistemic-session-warmup-gpu-residency!
                   sess g tenc prn
                   enable-trace-jit?: (or enable-trace-jit? (trace-jit-wave-bridge? trace-jit-opt))))
         (moe-sp (and enable-moe-sp? prn (moe-sparse-driver-create g tenc prn moe-active-k)))
         (qsess  (cond
                   ((canonical-quotient-session? quotient-opt) quotient-opt)
                   ((eq? verify-mode 'canonical-quotient-zero-ulp)
                    (make-bpe-quotient-session
                      (model-session-vocab-size sess)
                      (lambda (tid) (model-session-decode-tokens->string sess (list tid)))
                      policy: quotient-policy))
                   (else #f)))
         (df-sp  (current-epistemic-collapse-think-oopp-spec))
         (df-pth (or dflash-path
                     (and (not keg3-path) (:- (.@ df-sp dflash-auto-discover) :boolean)
                          (let ((st (gpu-program-store g)))
                            (and st (let-values (((gp _o _t _n) (gguf-mmap-store-tensor-span st "token_embd.weight")))
                                      (and (string? gp) (dflash-resolve-companion-path g gp))))))))
         (df-blk (if (fx> dflash-block 0) dflash-block (:- (.@ df-sp dflash-block-size) :fixnum)))
         (df-kfr (:- (.@ df-sp dflash-frspec-k) :fixnum))
         (dflash (and df-pth (not keg3-path)
                      (let* ((df-ids (and (not (:- (.@ df-sp dflash-use-full-vocab-amx) :boolean))
                                          (model-session-ranked-shortlist-core sess df-kfr 0.26 0.68)))
                             (df (dflash-engine-create g block-size: df-blk max-frspec-k: df-kfr frspec-ids-opt: df-ids)))
                        (and df (dflash-engine-load-safetensors! df df-pth)
                             (begin (dflash-engine-install-tap-hook! df tenc) df)))))
         (eff-sl (or sub-ms-slot (and (not keg3-path) (not dflash) (make-mtp-sub-ms-draft-slot sess))))
         (jdrv   (create-jacobi-device-driver g tenc max-j: 0 init-budget: 0 pruner-opt: prn sub-ms-slot: eff-sl quotient-opt: qsess))
         (_bp    (when (and eff-sl (not sub-ms-slot) (not keg3-path) (not dflash))
                   (jacobi-device-set-b1-presync-fn! jdrv (lambda (tk) (model-session-mtp-sync-b1-pre! sess tk)))
                   (jacobi-device-set-b1-cooldown-stash-fn! jdrv (lambda (tk) (model-session-mtp-stash-b1-cooldown! sess tk)))
                   (jacobi-device-set-non-mtp-postsync-fn! jdrv
                     (lambda (out-acc n-acc pos0)
                       (model-session-mtp-prefill-chunk! sess out-acc (fx- n-acc 1) pos0 (fx- n-acc 1))))
                   (jacobi-device-set-non-mtp-post-cooldown-stash-fn! jdrv
                     (lambda (out-acc n-acc pos0)
                       (model-session-mtp-stash-non-mtp-post-cooldown! sess out-acc n-acc pos0)))))
         (tjb    (cond
                   ((trace-jit-wave-bridge? trace-jit-opt)
                    (when qsess (trace-jit-bridge-set-quotient! (:- trace-jit-opt trace-jit-wave-bridge) qsess))
                    trace-jit-opt)
                   (enable-trace-jit? (create-trace-jit-wave-bridge prog-opt: g promote-hits: 1 quotient-opt: qsess))
                   (else #f)))
         (ecb    (create-epistemic-context-wave-bridge g pruner-opt: prn))
         (ws     (create-epistemic-wave-session jdrv moe-sparse-opt: moe-sp trace-jit-opt: tjb epistemic-ctx-opt: ecb))
         (_dfgov (when dflash
                   (set! (dflash-block-engine-governor dflash)
                         (epistemic-wave-session-entropy-gov ws))
                   (pb-session-attach-dflash! ws dflash)
                   (let ((pd (and g (pre-wired-expert-slab-driver-for-prog g))))
                     (when (and pd (pre-wired-expert-slab-driver-inram-strided? pd) (pre-wired-expert-slab-driver-coal-ready? pd))
                       (pre-wired-expert-slab-driver-set-certificate! pd BoundedKlCert.)))))
         (eagle  (and keg3-path
                      (let ((e (eagle-engine-create g governor: (epistemic-wave-session-entropy-gov ws)
                                                    max-frspec-k: max-frspec-k)))
                        (and e (eagle-engine-load-keg3! e keg3-path)
                             (begin
                               (eagle-engine-install-tap-hook! e tenc)
                               (dynamic-wind
                                 void
                                 (lambda () (eagle-engine-keg3-step! e 0 0 1 #t))
                                 (lambda () (eagle-engine-reset-draft-kv! e)))
                               (pb-session-attach-eagle! ws e)
                               e)))))
         (greg   (create-grammar-catalog-registry))
         (codec  (make-model-session-bpe-codec sess))
         (gpool  (create-banked-gdn-pool))
         (ehook  (epistemic-session-attach-default-entropy-hook! g tenc c4stk prn (epistemic-wave-session-entropy-gov ws))))
    (make-epistemic-chat-driver
      sess cart jdrv ws greg codec q4ar c4stk pvm-b pvm-al s32bk eagle dflash tjb qsess gpool #f 0 0 0 0 0 #f
      (make-s32vector 64 0) (make-s32vector 65 0)
      '() #f #f
      0.0 0.0 0 ehook)))

(def (epistemic-chat-release-mimo-pool! (drv : epistemic-chat-driver)) => :void
  (using (d drv :- epistemic-chat-driver)
    (when (banked-gdn-pool? d.mimo-gdn-pool)
      (mimo-release-gdn-pool! (:- d.mimo-gdn-pool banked-gdn-pool))))
  (void))

(def (epistemic-chat-reset! (drv : epistemic-chat-driver)) => :void
  (using (d drv :- epistemic-chat-driver)
    (model-session-reset! d.sess)
    (c4-rewriter-stack-on-turn-reset! d.c4-stack)
    (cartridge-manager-reset! d.cartridge)
    (pb-session-reset! d.wave-sess 0)
    (when d.dflash-engine (dflash-engine-reset! d.dflash-engine))
    (set! d.cur-tok 0) (set! d.turn-seq 0) (set! d.last-plan #f)
    (set! d.tape-ids '()) (set! d.drafter-seeded? #f)
    (set! d.total-pf-ms 0.0) (set! d.total-dec-ms 0.0) (set! d.total-dec-toks 0))
  (void))

(def (epistemic-chat-attach-thought-transducer! (drv : epistemic-chat-driver) tr) => :void
  (set! (epistemic-chat-driver-thought-tr drv) tr)
  (void))

(def (epistemic-chat-clear-thought-transducer! (drv : epistemic-chat-driver)) => :void
  (set! (epistemic-chat-driver-thought-tr drv) #f)
  (set-prefill-post-softcap-mu2! 0.0)
  (void))

(def (epistemic-chat-clear-grammar! (drv : epistemic-chat-driver)) => :void
  (using (d drv :- epistemic-chat-driver)
    (pb-session-attach-grammar! d.wave-sess #f #f #f))
  (void))

(def (epistemic-chat-set-verify-mode! (drv : epistemic-chat-driver)
                                      (mode : :symbol := 'strict-bit-zero-ulp)
                                      policy:       (policy : :symbol := 'whitespace-punct)
                                      quotient-opt: (quotient-opt #f)
                                      normalizer:   (normalizer #f)) => :symbol
  (using (d drv :- epistemic-chat-driver)
    (let ((qs (cond
                ((eq? mode 'strict-bit-zero-ulp) #f)
                ((canonical-quotient-session? quotient-opt) quotient-opt)
                ((eq? mode 'canonical-quotient-zero-ulp)
                 (make-bpe-quotient-session
                   (model-session-vocab-size d.sess)
                   (lambda (tid) (model-session-decode-tokens->string d.sess (list tid)))
                   policy: policy normalizer: normalizer))
                (else (error "epistemic-chat-set-verify-mode!: unknown verify-mode" mode)))))
      (set! d.quotient-sess qs)
      (jacobi-device-set-quotient! d.jdrv qs)
      (when (trace-jit-wave-bridge? d.trace-jit)
        (trace-jit-bridge-set-quotient! (:- d.trace-jit trace-jit-wave-bridge) qs))
      mode)))

(def (epistemic-chat-export-trace-gossip (drv : epistemic-chat-driver)
                                         min-k: (min-k : :fixnum := 8)) => :list
  (let ((tjb (epistemic-chat-driver-trace-jit drv)))
    (if (trace-jit-wave-bridge? tjb)
      (trace-jit-bridge-export-gossip-frames (:- tjb trace-jit-wave-bridge) min-k: min-k)
      '())))

(def (epistemic-chat-admit-trace-gossip! (drv : epistemic-chat-driver) frame-or-list)
  (let ((tjb (epistemic-chat-driver-trace-jit drv)))
    (cond
      ((not (trace-jit-wave-bridge? tjb)) (values #f 'trace-jit-disabled))
      ((u8vector? frame-or-list)
       (trace-jit-bridge-admit-gossip-frame! (:- tjb trace-jit-wave-bridge) frame-or-list))
      ((list? frame-or-list)
       (trace-jit-bridge-admit-gossip-batch! (:- tjb trace-jit-wave-bridge) frame-or-list))
      (else (values #f 'invalid-gossip-payload)))))

(def (%attach-compiled-grammar! (d : epistemic-chat-driver) (gname : :symbol) (hard-r1? : :boolean)) => :boolean
  (let ((snap (pin-turn-grammar-snapshot gname (fx+ d.turn-seq 1) d.grammar-reg)))
    (if (not (grammar-turn-snapshot? snap))
      #f
      (let-values (((ora raw) (make-lr-structural-oracle-iface snap d.bpe-codec)))
        (pb-session-attach-grammar! d.wave-sess ora hard-r1? raw)
        #t))))

(def (epistemic-chat-attach-json-schema! (drv : epistemic-chat-driver)
                                         (name : :symbol)
                                         (schema-json : :string)
                                         (hard-r1? : :boolean := #t)
                                         (mode : :symbol := 'object)) => :boolean
  (using (d drv :- epistemic-chat-driver)
    (let-values (((ok? _why _ent)
                  (compile-json-schema-r1-grammar! name schema-json mode: mode reg: d.grammar-reg)))
      (and ok? (%attach-compiled-grammar! d name hard-r1?)))))

(def (epistemic-chat-attach-json-template! (drv : epistemic-chat-driver)
                                           (name : :symbol)
                                           (template-json : :string)
                                           (hard-r1? : :boolean := #t)
                                           (mode : :symbol := 'object)) => :boolean
  (using (d drv :- epistemic-chat-driver)
    (let-values (((ok? _why _ent)
                  (compile-json-template-r1-grammar! name template-json mode: mode reg: d.grammar-reg)))
      (and ok? (%attach-compiled-grammar! d name hard-r1?)))))

(def (epistemic-chat-attach-antlr4! (drv : epistemic-chat-driver)
                                    (name : :symbol)
                                    (g4-source : :string)
                                    (hard-r1? : :boolean := #t)) => :boolean
  (using (d drv :- epistemic-chat-driver)
    (let-values (((ok? _why _ent)
                  (compile-antlr4-r1-grammar! name g4-source reg: d.grammar-reg)))
      (and ok? (%attach-compiled-grammar! d name hard-r1?)))))
