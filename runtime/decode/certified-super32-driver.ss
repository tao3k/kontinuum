;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Law 7 Single-CB GPU-Resident Anchor-First Certified Super32 Attention Bank
;;; & Streaming Multi-Token `graph-tape-encoder` Op-Rewriter
;;; (`runtime/decode/certified-super32-driver.ss`, RFC-0006 & ADR-0246).
;;;
;;; Formal Proofs: `CertifiedContinuumSuper32Safety.lean` (Theorems C-1..C-8 &
;;; `[RED-NEG-C-1..5]`) + `ics_certified_continuum_super32_spec.qnt`.
;;;
;;; Key Properties:
;;;   - ZERO binary Dual Mode: ONE unified GPU kernel serves ALL
;;;     `InformationCertificate.` tiers (`ZeroUlpExactCert.`,
;;;     `ArgmaxInvariantCert.`, `BoundedKlCert.`, `CanonicalQuotientCert.`).
;;;   - ZERO host KV/Q readbacks & ZERO extra Command Buffers: inside the SAME
;;;     decode CB right before `+mg-op-gqa-attn+`, emits:
;;;       1) O(1) incremental GPU `[K_min, K_max]` tail-block envelope update
;;;          (`kont_gqa_certified_env_range_f16`, 1 block per decode step!),
;;;       2) Anchor-First Directed-Affine Certified Super32 Attention
;;;          (`kont_gqa_certified_super32_f16_d{128,256,512}` / `_generic`).
;;;   - Dedicated GPU library slot `+gqa-certified-super32-lib-slot+ = 2`
;;;     (zero conflict with slots 0, 1, 3, 4, 5, 6, 7).
;;;   - Model-blind global FP16 discovery (SWA & GDN excluded automatically).
;;;   - Explicit leak-free `certified-super32-bank-free!`.
;;;   - Strictly ZERO C/FFI imports, ZERO raw OS mutexes, ZERO mutable globals.

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops f32->u32-bits)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-certified-attn-ast
                 emit-gqa-certified-super32-f16-msl)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert.
                 coerce-information-certificate
                 cert-effective-super32-cutoff
                 cert-effective-super32-z-alpha
                 cert-effective-super32-eps-mass
                 cert-topology-adapted-eps-mass
                 +cert-min-thermo-mid-blocks+
                 cert-admit-anchor-first-super32?
                 cert-admit-batched-certified-super32?
                 cert-admit-envelope-sync?
                 cert-effective-kv-bpat-bytes)
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss"
        "certified-envelope-sync.ss"
        "certified-mimo-splitk-plan.ss")

(export
  +gqa-certified-super32-lib-slot+
  +certified-super32-max-batch+
  (struct-out certified-super32-layer-slot)
  (struct-out certified-super32-bank)
  certified-super32-bank-discover!
  certified-super32-bank-free!
  certified-super32-bank-set-certificate!
  certified-super32-bank-set-org-anchors!
  certified-super32-bank-clear-org-anchors!
  certified-super32-bank-invalidate-envelopes!
  certified-super32-bank-sync-range!
  certified-super32-bank-sync-full!
  certified-super32-bank-reset-silicon-stats!
  certified-super32-bank-read-silicon-stats!
  certified-super32-bank-prepare-step!
  certified-super32-bank-auto-pre-submit!
  certified-super32-bank-install-rewriter!
  certified-super32-bank-restore-rewriter!
  with-certified-super32-rewriter
  certified-super32-bank-stats
  CertifiedSuper32AttentionBank.)

(def +gqa-certified-super32-lib-slot+ 2)
(def +certified-super32-max-batch+    16)

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(defstruct certified-super32-layer-slot
  ((layer-idx            : :fixnum)
   (op-idx               : :fixnum)
   (q-bid                : :fixnum)
   (k-bid                : :fixnum)
   (v-bid                : :fixnum)
   (o-bid                : :fixnum)
   (kmin-bid             : :fixnum)
   (kmax-bid             : :fixnum)
   (anchor-mask-bid      : :fixnum)
   (anchor-words         : :fixnum)
   (h-q                  : :fixnum)
   (h-kv                 : :fixnum)
   (head-dim             : :fixnum)
   (kv-cap               : :fixnum)
   (cap-blocks           : :fixnum)
   (swa-window           : :fixnum)
   (scale-u32            : :integer)
   (scale-f32            : :flonum)
   (gated-q              : :fixnum)
   (kv-bytes-per-block   : :fixnum)
   (env-bytes-per-block  : :fixnum)
   ;; Live incremental GPU envelope state (Theorem C-7)
   (env-epoch            : :fixnum)
   (env-compaction-epoch : :fixnum)
   (indexed-n-kv         : :fixnum)
   (org-anchor-count     : :fixnum)
   ;; Telemetry counters
   (full-env-builds      : :fixnum)
   (incr-env-updates     : :fixnum)
   (env-blocks-rebuilt   : :fixnum)
   (rewritten-waves      : :fixnum)
   (bypass-waves         : :fixnum)
   ;; Appended at tail for binary struct ABI safety (`IE-1a..1d`)
   (env-prefix-epoch     : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#certified-super32-layer-slot)

(defstruct certified-super32-bank
  (prog
   certificate
   (sink-blocks      : :fixnum)
   (local-blocks     : :fixnum)
   (n-total-layers   : :fixnum)
   (has-recurrent?   : :boolean)
   (active-seq-len   : :fixnum)
   (active-pos0      : :fixnum)
   (active-batch     : :fixnum)
   (active-run-lm?   : :boolean)
   (last-b1-linear?  : :boolean)
   (step-nonce       : :fixnum)
   (auto-waves       : :fixnum)
   (batch-rewrites   : :fixnum)
   (p-env            : :fixnum)
   (p-d128           : :fixnum)
   (p-d256           : :fixnum)
   (p-d512           : :fixnum)
   (p-generic        : :fixnum)
   (p-b-d128         : :fixnum)
   (p-b-d256         : :fixnum)
   (p-b-d512         : :fixnum)
   splitk-bundle
   (stats-buf-id     : :fixnum)
   (wave-ctrl-buf-id : :fixnum)
   (zero-u32         : :u32vector)
   (stats-u32        : :u32vector)
   (wave-ctrl-u32    : :u32vector)
   (layers           : :vector)
   layers-by-op
   (freed?           : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#certified-super32-bank)

(def (%select-certified-pso (b : certified-super32-bank) (head-dim : :fixnum))
  (cond
    ((fx= head-dim 128) (values b.p-d128 256))
    ((fx= head-dim 256) (values b.p-d256 256))
    ((fx= head-dim 512) (values b.p-d512 256))
    (else               (values b.p-generic 128))))

(def (%select-certified-batch-pso (b : certified-super32-bank) (head-dim : :fixnum)) => :fixnum
  (cond
    ((fx= head-dim 128) b.p-b-d128)
    ((fx= head-dim 256) b.p-b-d256)
    ((fx= head-dim 512) b.p-b-d512)
    (else               -1)))

(def (%write-certified-wave-ctrl! (b : certified-super32-bank)
                                  (pos0 : :fixnum)
                                  (hist-blks : :fixnum)
                                  (batch : :fixnum)
                                  (seq-len : :fixnum)) => :void
  (when (and (not b.freed?) (fx>= b.wave-ctrl-buf-id 0))
    (u32vector-set! b.wave-ctrl-u32 0 (fxmax 0 pos0))
    (u32vector-set! b.wave-ctrl-u32 1 (fxmax 0 hist-blks))
    (u32vector-set! b.wave-ctrl-u32 2 (fxmax 1 batch))
    (u32vector-set! b.wave-ctrl-u32 3 (fxmax 1 seq-len))
    (gpu-prog-write-u32! b.prog b.wave-ctrl-buf-id 0 b.wave-ctrl-u32 4))
  (void))

;; Model-blind discovery across all global FP16 `+mg-op-gqa-attn+` ops in `prog`.
;; Automatically excludes SWA (`swa > 0`) and GDN layers by compiled topology!
(def (certified-super32-bank-discover!
       prog
       certificate: (cert ZeroUlpExactCert.)
       sink-blocks: (sink-blks : :fixnum := 2)
       local-blocks: (local-blks : :fixnum := 2)) => certified-super32-bank
  (let* ((c   (coerce-information-certificate cert))
         (msl (emit-gqa-certified-super32-f16-msl))
         (rc  (gpu-prog-load-library! prog +gqa-certified-super32-lib-slot+ msl 1)))
    (when (< rc 0)
      (error "certified-super32-bank-discover!: failed to compile certified Super32 library" rc))
    (let ((penv  (gpu-prog-resolve-pso! prog +gqa-certified-super32-lib-slot+ "kont_gqa_certified_env_range_f16" -1 0 0 0 0))
          (p128  (gpu-prog-resolve-pso! prog +gqa-certified-super32-lib-slot+ "kont_gqa_certified_super32_f16_d128" -1 0 0 0 0))
          (p256  (gpu-prog-resolve-pso! prog +gqa-certified-super32-lib-slot+ "kont_gqa_certified_super32_f16_d256" -1 0 0 0 0))
          (p512  (gpu-prog-resolve-pso! prog +gqa-certified-super32-lib-slot+ "kont_gqa_certified_super32_f16_d512" -1 0 0 0 0))
          (pgen  (gpu-prog-resolve-pso! prog +gqa-certified-super32-lib-slot+ "kont_gqa_certified_super32_f16_generic" -1 0 0 0 0))
          (pb128 (gpu-prog-resolve-pso! prog +gqa-certified-super32-lib-slot+ "kont_gqa_certified_super32_batch_f16_d128" -1 0 0 0 0))
          (pb256 (gpu-prog-resolve-pso! prog +gqa-certified-super32-lib-slot+ "kont_gqa_certified_super32_batch_f16_d256" -1 0 0 0 0))
          (pb512 (gpu-prog-resolve-pso! prog +gqa-certified-super32-lib-slot+ "kont_gqa_certified_super32_batch_f16_d512" -1 0 0 0 0))
          (sbid  (gpu-prog-alloc-raw-buf! prog 16 0))
          (wcbid (gpu-prog-alloc-raw-buf! prog 16 0)))
      (when (or (< penv 0) (< p128 0) (< p256 0) (< p512 0) (< pgen 0)
                (< pb128 0) (< pb256 0) (< pb512 0) (< sbid 0) (< wcbid 0))
        (when (>= sbid 0) (gpu-prog-free-buf! prog sbid))
        (when (>= wcbid 0) (gpu-prog-free-buf! prog wcbid))
        (error "certified-super32-bank-discover!: failed to resolve PSOs or stats/ctrl buffers"
               penv p128 p256 p512 pgen pb128 pb256 pb512 sbid wcbid))
      (let* ((nops (:- (gpu-prog-op-count prog) :fixnum))
             (bb   (gpu-program-buf-bytes prog))
             (meta (make-u32vector +gpu-op-meta-u32s+ 0))
             (tot-layers 0)
             (has-rec?   #f)
             (slots-rev
               (let lp ((i 0) (lidx 0) (acc '()))
                 (if (fx>= i nops)
                   acc
                   (begin
                     (gpu-prog-read-op prog i meta)
                     (let ((kind (u32vector-ref meta 0)))
                       (cond
                         ((fx= kind +mg-op-gdn-recurrence+)
                          (set! tot-layers (fx+ tot-layers 1))
                          (set! has-rec? #t)
                          (lp (fx+ i 1) lidx acc))
                         ((fx= kind +mg-op-gqa-attn+)
                          (set! tot-layers (fx+ tot-layers 1))
                          (let* ((q-b    (u32vector-ref meta 1))
                                 (k-b    (u32vector-ref meta 2))
                                 (v-b    (u32vector-ref meta 3))
                                 (o-b    (u32vector-ref meta 4))
                                 (h-q    (u32vector-ref meta 25))
                                 (h-kv   (u32vector-ref meta 26))
                                 (d      (u32vector-ref meta 27))
                                 (raw-kc (u32vector-ref meta 28))
                                 (gatedq (u32vector-ref meta 29))
                                 (swa    (u32vector-ref meta 30))
                                 (sc32   (u32vector-ref meta 33))
                                 (scf32  (u32-bits->f32-exact sc32))
                                 (kbytes (if (and (vector? bb) (fx>= k-b 0) (fx< k-b (vector-length bb)))
                                           (:- (vector-ref bb k-b) :fixnum) 0))
                                 (kcap   (if (fx> raw-kc 0)
                                           raw-kc
                                           (if (and (fx> h-kv 0) (fx> d 0) (fx> kbytes 0))
                                             (fxquotient kbytes (fx* h-kv d 2))
                                             0)))
                                 (elems  (fx* kcap h-kv d))
                                 (f16?   (and (fx> elems 0) (fx= kbytes (fx* elems 2))))
                                 (cap-b  (fxmax 1 (fxquotient (fx+ kcap 31) 32)))
                                 (awords (fxmax 1 (fxquotient (fx+ cap-b 31) 32)))
                                 (env-sz (fx* h-kv cap-b d 2))
                                 ;; `+ h-kv * cap-b * 2` tail bytes for per-block FP16 L2 Crest Factor (`Theorem C-12`)!
                                 (mx-sz  (fx+ env-sz (fx* h-kv cap-b 2)))
                                 (kv-bpb (fx* 32 h-kv d 4))
                                 (en-bpb (fx+ (fx* h-kv d 4) (fx* h-kv 2))))
                            (if (and f16? (fx= swa 0) (fx> h-q 0) (fx> h-kv 0)
                                     (fx> d 0) (fx<= d 512) (fx= (fxmodulo d 32) 0)
                                     (fx= (fxmodulo h-q h-kv) 0))
                              (let* ((mn-b (gpu-prog-alloc-raw-buf! prog env-sz 0))
                                     (mx-b (gpu-prog-alloc-raw-buf! prog mx-sz 0))
                                     (am-b (gpu-prog-alloc-raw-buf! prog (fx* awords 4) 0)))
                                (if (or (< mn-b 0) (< mx-b 0) (< am-b 0))
                                  (begin
                                    (when (>= mn-b 0) (gpu-prog-free-buf! prog mn-b))
                                    (when (>= mx-b 0) (gpu-prog-free-buf! prog mx-b))
                                    (when (>= am-b 0) (gpu-prog-free-buf! prog am-b))
                                    (lp (fx+ i 1) lidx acc))
                                  (begin
                                    (gpu-prog-write-u32! prog am-b 0 (make-u32vector awords 0) awords)
                                    (lp (fx+ i 1) (fx+ lidx 1)
                                        (cons (make-certified-super32-layer-slot
                                                lidx i q-b k-b v-b o-b mn-b mx-b am-b awords
                                                h-q h-kv d kcap cap-b swa sc32 scf32 gatedq kv-bpb en-bpb
                                                -1 -1 0 0 0 0 0 0 0 -1)
                                              acc)))))
                              (lp (fx+ i 1) lidx acc))))
                         (else
                          (lp (fx+ i 1) lidx acc))))))))
             (slots (list->vector (reverse slots-rev)))
             (by-op (make-hash-table))
             (max-hq 1)
             (max-d  128))
        (do ((i 0 (fx+ i 1))) ((fx>= i (vector-length slots)))
          (let ((s (:- (vector-ref slots i) certified-super32-layer-slot)))
            (hash-put! by-op (certified-super32-layer-slot-op-idx s) s)
            (set! max-hq (fxmax max-hq (certified-super32-layer-slot-h-q s)))
            (set! max-d  (fxmax max-d  (certified-super32-layer-slot-head-dim s)))))
        (let ((z4     (make-u32vector 4 0))
              (sk-bnd (certified-mimo-bundle-resolve!
                        prog +gqa-certified-super32-lib-slot+
                        +certified-super32-max-batch+ max-hq max-d
                        (fx> (vector-length slots) 0))))
          (gpu-prog-write-u32! prog sbid 0 z4 4)
          (gpu-prog-write-u32! prog wcbid 0 z4 4)
          (make-certified-super32-bank
            prog c (fxmax 1 sink-blks) (fxmax 1 local-blks)
            (fxmax (vector-length slots) tot-layers) has-rec?
            0 0 1 #t #t 0 0 0
            penv p128 p256 p512 pgen pb128 pb256 pb512 sk-bnd
            sbid wcbid z4 (make-u32vector 4 0) (make-u32vector 4 0)
            slots by-op #f))))))

(def (certified-super32-bank-free! (bank : certified-super32-bank)) => :void
  (using (b bank :- certified-super32-bank)
    (unless b.freed?
      (set! b.freed? #t)
      (when (certified-mimo-splitk-bundle? b.splitk-bundle)
        (certified-mimo-bundle-free! b.prog (:- b.splitk-bundle certified-mimo-splitk-bundle)))
      (do ((i 0 (fx+ i 1))) ((fx>= i (vector-length b.layers)))
        (using (s (vector-ref b.layers i) :- certified-super32-layer-slot)
          (when (>= s.kmin-bid 0) (gpu-prog-free-buf! b.prog s.kmin-bid))
          (when (>= s.kmax-bid 0) (gpu-prog-free-buf! b.prog s.kmax-bid))
          (when (>= s.anchor-mask-bid 0) (gpu-prog-free-buf! b.prog s.anchor-mask-bid))))
      (when (>= b.stats-buf-id 0)
        (gpu-prog-free-buf! b.prog b.stats-buf-id))
      (when (>= b.wave-ctrl-buf-id 0)
        (gpu-prog-free-buf! b.prog b.wave-ctrl-buf-id))))
  (void))

(def (certified-super32-bank-set-certificate! (bank : certified-super32-bank) cert) => :void
  (using (b bank :- certified-super32-bank)
    (set! b.certificate (coerce-information-certificate cert))
    (set! b.step-nonce (fx+ b.step-nonce 1)))
  (void))

;; Upload `OrgContext` / `ISO GQL` Causal-Star anchor block indices ONCE per turn
;; into each global layer's tiny `<= 128 B` GPU bitmask (ZERO per-token upload!).
(def (certified-super32-bank-set-org-anchors!
       (bank : certified-super32-bank)
       (anchor-blocks : :list)) => :fixnum
  (using (b bank :- certified-super32-bank)
    (let ((total 0))
      (do ((i 0 (fx+ i 1))) ((fx>= i (vector-length b.layers)))
        (using (s (vector-ref b.layers i) :- certified-super32-layer-slot)
          (let ((mask (make-u32vector s.anchor-words 0))
                (cnt  0))
            (for-each
              (lambda (blk)
                (when (and (fixnum? blk) (fx>= blk 0) (fx< blk s.cap-blocks))
                  (let* ((wi  (fxarithmetic-shift-right blk 5))
                         (bit (fxarithmetic-shift-left 1 (fxand blk 31)))
                         (old (u32vector-ref mask wi)))
                    (when (fx= (fxand old bit) 0)
                      (u32vector-set! mask wi (fxior old bit))
                      (set! cnt (fx+ cnt 1))))))
              anchor-blocks)
            (gpu-prog-write-u32! b.prog s.anchor-mask-bid 0 mask s.anchor-words)
            (set! s.org-anchor-count cnt)
            (set! total cnt))))
      total)))

(def (certified-super32-bank-clear-org-anchors! (bank : certified-super32-bank)) => :void
  (certified-super32-bank-set-org-anchors! bank '())
  (void))

(def (certified-super32-bank-invalidate-envelopes! (bank : certified-super32-bank)) => :void
  (using (b bank :- certified-super32-bank)
    (do ((i 0 (fx+ i 1))) ((fx>= i (vector-length b.layers)))
      (using (s (vector-ref b.layers i) :- certified-super32-layer-slot)
        (set! s.indexed-n-kv 0)
        (set! s.env-epoch -1)
        (set! s.env-compaction-epoch -1)
        (set! s.env-prefix-epoch -1))))
  (void))

;; Prefix-safe single-CB GPU range envelope sync (`[start-blk .. end-blk)`).
;; Used for both initial/reset full builds (`start-blk = 0, full? = #t`) and
;; O(1) incremental monotonic tail appends (`start-blk = complete-blks, full? = #f`).
(def (certified-super32-bank-sync-range!
       (bank : certified-super32-bank)
       (start-blk : :fixnum)
       (end-blk : :fixnum)
       (seq-len : :fixnum)
       (full? : :boolean := #f)) => :boolean
  (using (b bank :- certified-super32-bank)
    (let ((ok? (certified-env-dispatch-range-1cb!
                 b.prog b.p-env b.layers start-blk end-blk seq-len full?
                 certified-super32-layer-slot-k-bid
                 certified-super32-layer-slot-kmin-bid
                 certified-super32-layer-slot-kmax-bid
                 certified-super32-layer-slot-h-kv
                 certified-super32-layer-slot-head-dim
                 certified-super32-layer-slot-kv-cap
                 certified-super32-layer-slot-cap-blocks
                 (lambda (s is-full? n-span eff-len cur-ep cur-cep cur-pep)
                   (using (sl s :- certified-super32-layer-slot)
                     (if is-full?
                       (set! sl.full-env-builds (fx+ sl.full-env-builds 1))
                       (set! sl.incr-env-updates (fx+ sl.incr-env-updates 1)))
                     (set! sl.env-blocks-rebuilt (fx+ sl.env-blocks-rebuilt n-span))
                     (set! sl.indexed-n-kv eff-len)
                     (set! sl.env-epoch cur-ep)
                     (set! sl.env-compaction-epoch cur-cep)
                     (set! sl.env-prefix-epoch cur-pep))))))
      (set! b.active-seq-len seq-len)
      ok?)))

(def (certified-super32-bank-sync-full! (bank : certified-super32-bank) (seq-len : :fixnum)) => :boolean
  (certified-super32-bank-sync-range! bank 0 0 seq-len #t))

(def (%refresh-bank-tail-epochs! (b : certified-super32-bank) (cur-ep : :fixnum)
                                 (cur-cep : :fixnum) (cur-pep : :fixnum)) => :void
  (do ((i 0 (fx+ i 1))) ((fx>= i (vector-length b.layers)))
    (using (s (vector-ref b.layers i) :- certified-super32-layer-slot)
      (set! s.env-epoch cur-ep)
      (set! s.env-compaction-epoch cur-cep)
      (set! s.env-prefix-epoch cur-pep)))
  (void))

(def (certified-super32-bank-reset-silicon-stats! (bank : certified-super32-bank)) => :void
  (using (b bank :- certified-super32-bank)
    (gpu-prog-write-u32! b.prog b.stats-buf-id 0 b.zero-u32 4))
  (void))

;; Returns `(values hw-skipped-head-blocks hw-eval-head-blocks hw-anchor-head-blocks)`.
(def (certified-super32-bank-read-silicon-stats! (bank : certified-super32-bank))
  (using (b bank :- certified-super32-bank)
    (gpu-prog-read-u32! b.prog b.stats-buf-id 0 b.stats-u32 4)
    (values (u32vector-ref b.stats-u32 0)
            (u32vector-ref b.stats-u32 1)
            (u32vector-ref b.stats-u32 2))))

;; Inform the bank of the upcoming decode step's sequence length (`pos0 + 1`).
;; When envelopes are already synced for streaming decode, keeps `tenc`'s compiled
;; tape 100% cache-hot (`0.02 ms` `pos0+1` patch instead of `12 ms` full re-encode!).
(def (certified-super32-bank-prepare-step!
       (bank : certified-super32-bank)
       tenc-opt
       (seq-len : :fixnum)) => :void
  (using (b bank :- certified-super32-bank)
    (when (not (gpu-program-oopp-compacted? b.prog))
      (let* ((nl        (vector-length b.layers))
             (cur-ep    (gpu-prog-emuu-kv-write-epoch b.prog))
             (cur-cep   (gpu-prog-emuu-kv-compaction-epoch b.prog))
             (cur-pep   (gpu-prog-emuu-kv-prefix-epoch b.prog))
             ;; Theorem C-11: `ZeroUlpExactCert.` (`eps = 0`) skips envelope construction,
             ;; so steady streaming steps MUST NOT invalidate the compiled tape (`23/1` hit!).
             (uses-env? (and (fl> (cert-effective-super32-eps-mass b.certificate) 0.0)
                             (fl< (cert-effective-super32-z-alpha b.certificate) 1.0e5)))
             (hist-b    (if (fx> seq-len 1) (fxarithmetic-shift-right (fx- seq-len 1) 5) 0))
             (need-full?
               (and uses-env?
                    (fx> nl 0)
                    (using (s0 (vector-ref b.layers 0) :- certified-super32-layer-slot)
                      (and (cert-admit-envelope-sync?
                             b.certificate hist-b b.sink-blocks b.local-blocks
                             s0.kv-bytes-per-block s0.env-bytes-per-block)
                           (or (not (fx= s0.env-prefix-epoch cur-pep))
                               (fx<= s0.indexed-n-kv 0)
                               (fx> s0.indexed-n-kv seq-len)))))))
        (let ((old-seq b.active-seq-len))
          (cond
            ((and need-full? (fx> seq-len 1))
             (certified-super32-bank-sync-full! b (fx- seq-len 1)))
            ((and uses-env? (fx> nl 0))
             (%refresh-bank-tail-epochs! b cur-ep cur-cep cur-pep)))
          (set! b.active-seq-len seq-len)
          (set! b.active-pos0 (fxmax 0 (fx- seq-len 1)))
          (set! b.active-batch 1)
          (set! b.active-run-lm? #t)
          ;; Invalidate tape ONLY when envelope was rebuilt OR strictly crossing the
          ;; thermodynamic activation threshold (never on steady short prompts `nb <= thr`!).
          (let* ((thr        (fx+ b.sink-blocks (fx+ b.local-blocks +cert-min-thermo-mid-blocks+)))
                 (old-nb     (if (fx> old-seq 0) (fxquotient (fx+ old-seq 31) 32) 0))
                 (cur-nb     (if (fx> seq-len 0) (fxquotient (fx+ seq-len 31) 32) 0))
                 (crossed?   (and (fx> old-seq 0)
                                  (not (eq? (fx> old-nb thr) (fx> cur-nb thr))))))
            (when (and (graph-tape-encoder? tenc-opt) (or need-full? crossed?))
              (graph-tape-invalidate-tapes! (:- tenc-opt graph-tape-encoder))))))))
  (void))

;; Automatic `pre-submit-hook` for ALL `B in [1..16]`, `is_tree in {0, 1, 2}` waves
;; (`BatchedCertifiedSuper32AndStackSafety.lean` Theorems BC-1..BC-3 & `[RED-NEG-BC-3]`):
;;   - Fail-closed bypass whenever `gpu-program-oopp-compacted?` is `#t` (`layer_kv_pos[l] != pos0`).
;;   - `B = 1` linear: delegates to `certified-super32-bank-prepare-step!` (Theorem C-11
;;     zero-invalidation streaming!) and updates `wave_ctrl`.
;;   - `B in [2..16]` OR non-linear (`is_tree in {1, 2}`, incl. trailing-compacted
;;     `eff-K = 1` `M-Cone`): syncs `[0 .. hist_end)` ONCE per `(emuu-kv-write-epoch,
;;     emuu-kv-compaction-epoch)` (catching equal-length prompt overwrites fail-closed while
;;     performing `0` rebuilds across multi-step immutable-prefix `M-Cone`!), updates
;;     `16 B` `wave_ctrl` with ZERO tape invalidation!
(def (certified-super32-bank-auto-pre-submit!
       (bank : certified-super32-bank)
       (tenc : graph-tape-encoder)
       (B : :fixnum)
       (pos0 : :fixnum)
       (run-lm? : :boolean)) => :void
  (using (b bank :- certified-super32-bank)
    (set! b.active-run-lm? run-lm?)
    (when (and (not b.freed?) run-lm? (not (gpu-program-oopp-compacted? b.prog))
               (fx>= B 1) (fx<= B +certified-super32-max-batch+))
      (let* ((nl         (vector-length b.layers))
             (lin-b1?    (and (fx= B 1) (gpu-program-last-plan-linear? b.prog)))
             (uses-env?  (and (fl> (cert-effective-super32-eps-mass b.certificate) 0.0)
                              (fl< (cert-effective-super32-z-alpha b.certificate) 1.0e5)))
             (hist-blks  (if (fx> pos0 0) (fxarithmetic-shift-right pos0 5) 0))
             (hist-end   (fxarithmetic-shift-left hist-blks 5))
             (seq-len    (fx+ pos0 B)))
        ;; Prevent tape-cache aliasing when `B = 1` transitions between linear decode
        ;; and trailing-compacted `eff-K = 1` `M-Cone` (`is_tree = 2`).
        (when (and (fx= B 1) (not (eq? lin-b1? b.last-b1-linear?)))
          (set! b.last-b1-linear? lin-b1?)
          (graph-tape-invalidate-tapes! tenc))
        (if lin-b1?
          (begin
            (certified-super32-bank-prepare-step! bank tenc (fx+ pos0 1))
            (%write-certified-wave-ctrl! b pos0 hist-blks 1 (fx+ pos0 1)))
          (let* ((cur-ep   (gpu-prog-emuu-kv-write-epoch b.prog))
                 (cur-cep  (gpu-prog-emuu-kv-compaction-epoch b.prog))
                 (cur-pep  (gpu-prog-emuu-kv-prefix-epoch b.prog)))
            (when (and uses-env? (fx> nl 0) (fx> hist-end 0))
              (using (s0 (vector-ref b.layers 0) :- certified-super32-layer-slot)
                (when (cert-admit-envelope-sync?
                        b.certificate hist-blks b.sink-blocks b.local-blocks
                        s0.kv-bytes-per-block s0.env-bytes-per-block)
                  (let ((act (plan-incremental-env-sync
                               s0.indexed-n-kv pos0 cur-pep s0.env-prefix-epoch
                               cur-ep s0.env-epoch cur-cep s0.env-compaction-epoch)))
                    (cond
                      ((eq? act 'full-rebuild)
                       (certified-super32-bank-sync-full! bank hist-end))
                      ((pair? act)
                       (certified-super32-bank-sync-range!
                         bank (:- (car act) :fixnum) (:- (cdr act) :fixnum) hist-end #f))
                      ((eq? act 'zero-dispatch-refresh)
                       (%refresh-bank-tail-epochs! b cur-ep cur-cep cur-pep)))))))
            (set! b.active-seq-len seq-len)
            (set! b.active-pos0 pos0)
            (set! b.active-batch B)
            (%write-certified-wave-ctrl! b pos0 hist-blks B seq-len)))
        ;; Update Split-K tier state; invalidate tape ONLY on coarse Split-K tier transitions.
        (when (and (fx> nl 0) (certified-mimo-splitk-bundle? b.splitk-bundle))
          (using (s0 (vector-ref b.layers 0) :- certified-super32-layer-slot)
            (when (certified-mimo-bundle-prepare-wave!
                    (:- b.splitk-bundle certified-mimo-splitk-bundle) B seq-len hist-blks
                    b.sink-blocks b.local-blocks s0.h-q s0.h-kv s0.head-dim)
              (graph-tape-invalidate-tapes! tenc))))
        (set! b.auto-waves (fx+ b.auto-waves 1)))))
  (void))

;; Install 100% GPU-Resident Zero-Re-Encode 1-CB Unified Op-Rewriter + Pre-Submit Hook:
;;   - `B == 1` linear: O(1) tail envelope update + `kont_gqa_certified_super32_f16_d*`
;;     (patched in-place via `tape-patch-record-pos-plus-one!`).
;;   - `B in [2..16]` OR non-linear (`is_tree in {1, 2}` `Trace-JIT` / Tree / `M-Cone`):
;;     `kont_gqa_certified_super32_batch_f16_d*` reading GPU-authoritative `MgCertifiedPlan`
;;     (`%active-plan-buf`) and `wave_ctrl` (patched in-place via `tape-patch-record-batch-mul!`)!
;; Strictly inside the SAME single Metal 3 Command Buffer with ZERO CPU re-encode!
(def (certified-super32-bank-install-rewriter!
       (tenc : graph-tape-encoder)
       (bank : certified-super32-bank))
  (let* ((prev-op  (graph-tape-encoder-op-rewriter tenc))
         (prev-fn  (and prev-op (cdr prev-op)))
         (prev-pre (graph-tape-encoder-pre-submit-hook tenc))
         (prev-pfn (and prev-pre (cdr prev-pre))))
    (using (b bank :- certified-super32-bank)
      (graph-tape-set-pre-submit-hook!
        tenc
        (list 'certified-super32-auto (vector-length b.layers) (and prev-pre (car prev-pre)))
        (lambda (enc os oe B pos0 run-lm? akb)
          (certified-super32-bank-auto-pre-submit! bank enc B pos0 run-lm?)
          (when prev-pfn (prev-pfn enc os oe B pos0 run-lm? akb))))
      (graph-tape-set-op-rewriter!
        tenc
        (list 'certified-super32-bank
              (vector-length b.layers)
              (.@ b.certificate kind)
              (cert-effective-super32-eps-mass b.certificate)
              (cert-effective-super32-z-alpha b.certificate)
              b.step-nonce
              (and prev-op (car prev-op)))
        (lambda (i op B emit-tg! rem)
          (let ((kind (u32vector-ref op 0)))
            (cond
              ((and (not b.freed?) b.active-run-lm? (not (gpu-program-oopp-compacted? b.prog)) (fx= kind +mg-op-gqa-attn+))
               (let ((slot (hash-get b.layers-by-op i)))
                 (if (not (certified-super32-layer-slot? slot))
                   (if prev-fn (prev-fn i op B emit-tg! rem) 0)
                   (using (s slot :- certified-super32-layer-slot)
                     (let* ((lin-b1? (and (fx= B 1) (gpu-program-last-plan-linear? b.prog)))
                            (seq-len b.active-seq-len)
                            (cur-ep  (gpu-prog-emuu-kv-write-epoch b.prog))
                            (cur-cep (gpu-prog-emuu-kv-compaction-epoch b.prog))
                            ;; Theorem C-13: Model-blind Topology Union-Bound adaptive `eps_mass`.
                            (eps-m   (cert-topology-adapted-eps-mass
                                       b.certificate b.n-total-layers (vector-length b.layers)
                                       b.has-recurrent? s.scale-f32 s.head-dim))
                            (z-alp   (cert-effective-super32-z-alpha b.certificate))
                            (col     (graph-tape-encoder-patch-col tenc))
                            (pack    (fxior (fxarithmetic-shift-left (fxand b.sink-blocks #xFFFF) 16)
                                            (fxand b.local-blocks #xFFFF)))
                            (gq-aw   (fxior (fxarithmetic-shift-left (fxand s.gated-q #xFFFF) 16)
                                            (fxand s.anchor-words #xFFFF)))
                            (eps-u32 (f32->u32-bits eps-m))
                            (za-u32  (f32->u32-bits z-alp)))
                       (if lin-b1?
                         (let* ((eff-cut (cert-effective-super32-cutoff b.certificate (fxmax 1 seq-len)))
                                (hb-lin  (if (fx> seq-len 1) (fxarithmetic-shift-right (fx- seq-len 1) 5) 0))
                                (env-ok? (or (fl<= eps-m 0.0) (fl>= z-alp 1.0e5)
                                             (cert-admit-envelope-sync?
                                               b.certificate hb-lin b.sink-blocks b.local-blocks
                                               s.kv-bytes-per-block s.env-bytes-per-block)))
                                (admit?  (and env-ok?
                                              (cert-admit-anchor-first-super32?
                                                b.certificate s.swa-window 1 0
                                                seq-len s.kv-cap b.sink-blocks b.local-blocks
                                                cur-ep cur-ep cur-cep cur-cep
                                                seq-len eff-cut
                                                s.kv-bytes-per-block s.env-bytes-per-block))))
                           (if admit?
                             (begin
                               ;; Dispatch #1 (SAME CB, tape-cached!): O(1) 1-block tail `(K_mu, K_var, Crest)`!
                               (when (and (fl> eps-m 0.0) (fl< z-alp 1.0e5))
                                 (let ((b1 (emit-tg!
                                             b.p-env 1 s.h-kv 1 128 1 1
                                             `((0 ,(%h-dev s.k-bid))
                                               (1 ,(%h-dev s.kmin-bid))
                                               (2 ,(%h-dev s.kmax-bid)))
                                             `((3 ,s.h-kv ,seq-len ,s.head-dim ,s.kv-cap)
                                               (4 0 ,s.cap-blocks #xFFFFFFFF 0)))))
                                   (when col
                                     (tape-patch-record-pos-plus-one! col (fx+ b1 180)))
                                   (set! s.incr-env-updates (fx+ s.incr-env-updates 1))
                                   (set! s.env-blocks-rebuilt (fx+ s.env-blocks-rebuilt 1))))
                               ;; Dispatch #2 (SAME CB, tape-cached!): Split-K GQA-Shared Certified Super32
                               ;; for `seq-len >= 512`, or single-dispatch `kont_gqa_certified_super32_f16_d*` for short prompts!
                               (let* ((hb-est (fxarithmetic-shift-right (fxmax 0 (fx- seq-len 1)) 5))
                                      (nm-est (fxmax 0 (fx- hb-est (fx+ b.sink-blocks b.local-blocks))))
                                      (sk-rc  (if (and (certified-mimo-splitk-bundle? b.splitk-bundle)
                                                       (certified-mimo-splitk-bundle-active-splitk?
                                                         (:- b.splitk-bundle certified-mimo-splitk-bundle)))
                                                (certified-mimo-emit-layer!
                                                  (:- b.splitk-bundle certified-mimo-splitk-bundle) b.prog col emit-tg!
                                                  1 s.h-q s.h-kv s.head-dim s.kv-cap s.cap-blocks s.gated-q
                                                  gq-aw pack s.scale-u32 eps-u32 za-u32 eps-m z-alp nm-est
                                                  s.q-bid s.k-bid s.v-bid s.o-bid s.kmin-bid s.kmax-bid
                                                  s.anchor-mask-bid b.stats-buf-id b.wave-ctrl-buf-id)
                                                0)))
                                 (if (fx> sk-rc 0)
                                   (begin
                                     (set! s.rewritten-waves (fx+ s.rewritten-waves 1))
                                     1)
                                   (let-values (((pso tg-sz) (%select-certified-pso b s.head-dim)))
                                     (let ((b2 (emit-tg!
                                                 pso s.h-q 1 1 tg-sz 1 1
                                                 `((0 ,(%h-dev s.q-bid))
                                                   (1 ,(%h-dev s.k-bid))
                                                   (2 ,(%h-dev s.v-bid))
                                                   (3 ,(%h-dev s.o-bid))
                                                   (4 ,(%h-dev s.kmin-bid))
                                                   (5 ,(%h-dev s.kmax-bid))
                                                   (6 ,(%h-dev s.anchor-mask-bid))
                                                   (7 ,(%h-dev b.stats-buf-id)))
                                                 `((8  ,s.h-q ,s.h-kv ,seq-len ,s.head-dim)
                                                   (9  0 ,s.cap-blocks ,gq-aw ,pack)
                                                   (10 ,s.scale-u32 ,eps-u32 ,za-u32 ,s.kv-cap)))))
                                       (when col
                                         (tape-patch-record-pos-plus-one! col (fx+ b2 184)))
                                       (set! s.rewritten-waves (fx+ s.rewritten-waves 1))
                                       1))))))
                             (begin
                               (set! s.bypass-waves (fx+ s.bypass-waves 1))
                               (if prev-fn (prev-fn i op B emit-tg! rem) 0))))
                         ;; Path 2: Unified Batched / Tree / M-Cone (`B in [1..16]`, `is_tree in {0, 1, 2}`)
                         (let* ((pb     (%select-certified-batch-pso b s.head-dim))
                                (hb-bat (if (fx> b.active-pos0 0) (fxarithmetic-shift-right b.active-pos0 5) 0))
                                (env-ok? (or (fl<= eps-m 0.0) (fl>= z-alp 1.0e5)
                                             (cert-admit-envelope-sync?
                                               b.certificate hb-bat b.sink-blocks b.local-blocks
                                               s.kv-bytes-per-block s.env-bytes-per-block)))
                                (admit? (and (fx>= pb 0) env-ok?
                                             (cert-admit-batched-certified-super32?
                                               b.certificate s.swa-window B b.active-pos0 s.kv-cap
                                               b.sink-blocks b.local-blocks
                                               cur-ep s.env-epoch cur-cep s.env-compaction-epoch
                                               s.indexed-n-kv
                                               s.kv-bytes-per-block s.env-bytes-per-block))))
                           (if admit?
                             (let* ((hb-est (fxarithmetic-shift-right (fxmax 0 b.active-pos0) 5))
                                    (nm-est (fxmax 0 (fx- hb-est (fx+ b.sink-blocks b.local-blocks))))
                                    (sk-rc  (if (and (certified-mimo-splitk-bundle? b.splitk-bundle)
                                                     (certified-mimo-splitk-bundle-active-splitk?
                                                       (:- b.splitk-bundle certified-mimo-splitk-bundle)))
                                              (certified-mimo-emit-layer!
                                                (:- b.splitk-bundle certified-mimo-splitk-bundle) b.prog col emit-tg!
                                                B s.h-q s.h-kv s.head-dim s.kv-cap s.cap-blocks s.gated-q
                                                gq-aw pack s.scale-u32 eps-u32 za-u32 eps-m z-alp nm-est
                                                s.q-bid s.k-bid s.v-bid s.o-bid s.kmin-bid s.kmax-bid
                                                s.anchor-mask-bid b.stats-buf-id b.wave-ctrl-buf-id)
                                              0)))
                               (if (fx> sk-rc 0)
                                 (begin
                                   (set! s.rewritten-waves (fx+ s.rewritten-waves 1))
                                   (set! b.batch-rewrites (fx+ b.batch-rewrites 1))
                                   1)
                                 (let ((b2 (emit-tg!
                                             pb s.h-q B 1 256 1 1
                                             `((0 ,(%h-dev s.q-bid))
                                               (1 ,(%h-dev s.k-bid))
                                               (2 ,(%h-dev s.v-bid))
                                               (3 ,(%h-dev s.o-bid))
                                               (4 ,(%h-dev (%active-plan-buf b.prog)))
                                               (5 ,(%h-dev s.kmin-bid))
                                               (6 ,(%h-dev s.kmax-bid))
                                               (7 ,(%h-dev s.anchor-mask-bid))
                                               (8 ,(%h-dev b.stats-buf-id))
                                               (9 ,(%h-dev b.wave-ctrl-buf-id)))
                                             `((10 ,s.h-q ,s.h-kv ,s.head-dim ,s.cap-blocks)
                                               (11 ,gq-aw ,pack ,s.kv-cap 0)
                                               (12 ,s.scale-u32 ,eps-u32 ,za-u32 0)))))
                                   ;; Patch `gy = B` in-place across dyadic batch class (`100%` tape cache hit!)
                                   (when col
                                     (tape-patch-record-batch-mul! col (fx+ b2 12) 1))
                                   (set! s.rewritten-waves (fx+ s.rewritten-waves 1))
                                   (set! b.batch-rewrites (fx+ b.batch-rewrites 1))
                                   1)))
                             (begin
                               (set! s.bypass-waves (fx+ s.bypass-waves 1))
                               (if prev-fn (prev-fn i op B emit-tg! rem) 0)))))))))
              (prev-fn (prev-fn i op B emit-tg! rem))
              (else 0))))))
    (graph-tape-invalidate-tapes! tenc)
    (vector 'certified-super32-saved prev-op prev-pre)))

(def (certified-super32-bank-restore-rewriter! (tenc : graph-tape-encoder) prev) => :void
  (cond
    ((and (vector? prev) (fx= (vector-length prev) 3) (eq? (vector-ref prev 0) 'certified-super32-saved))
     (let ((pop  (vector-ref prev 1))
           (ppre (vector-ref prev 2)))
       (if pop
         (graph-tape-set-op-rewriter! tenc (car pop) (cdr pop))
         (graph-tape-clear-op-rewriter! tenc))
       (if ppre
         (graph-tape-set-pre-submit-hook! tenc (car ppre) (cdr ppre))
         (graph-tape-clear-pre-submit-hook! tenc))))
    (prev
     (graph-tape-set-op-rewriter! tenc (car prev) (cdr prev))
     (graph-tape-clear-pre-submit-hook! tenc))
    (else
     (graph-tape-clear-op-rewriter! tenc)
     (graph-tape-clear-pre-submit-hook! tenc)))
  (graph-tape-invalidate-tapes! tenc)
  (void))

(def (with-certified-super32-rewriter (tenc : graph-tape-encoder) (bank : certified-super32-bank) thunk)
  (let ((prev (certified-super32-bank-install-rewriter! tenc bank)))
    (try
      (thunk)
      (finally
        (certified-super32-bank-restore-rewriter! tenc prev)))))

(def (certified-super32-bank-stats (bank : certified-super32-bank)) => :list
  (using (b bank :- certified-super32-bank)
    (let* ((n (vector-length b.layers))
           (rw 0) (bp 0) (fb 0) (iu 0) (rb 0))
      (do ((i 0 (fx+ i 1))) ((fx>= i n))
        (using (s (vector-ref b.layers i) :- certified-super32-layer-slot)
          (set! rw (fx+ rw s.rewritten-waves))
          (set! bp (fx+ bp s.bypass-waves))
          (set! fb (fx+ fb s.full-env-builds))
          (set! iu (fx+ iu s.incr-env-updates))
          (set! rb (fx+ rb s.env-blocks-rebuilt))))
      `((certificate         . ,(.@ b.certificate kind))
        (eps-mass-bound      . ,(.@ b.certificate eps-mass-bound))
        (global-layers       . ,n)
        (active-seq-len      . ,b.active-seq-len)
        (active-pos0         . ,b.active-pos0)
        (active-batch        . ,b.active-batch)
        (auto-waves          . ,b.auto-waves)
        (rewritten-waves     . ,rw)
        (batched-rewrites    . ,b.batch-rewrites)
        (bypass-waves        . ,bp)
        (full-env-builds     . ,fb)
        (incr-env-updates    . ,iu)
        (env-blocks-rebuilt      . ,rb)
        (splitk-exact-waves      . ,(if (certified-mimo-splitk-bundle? b.splitk-bundle)
                                      (certified-mimo-splitk-bundle-exact-waves (:- b.splitk-bundle certified-mimo-splitk-bundle)) 0))
        (splitk-collective-waves . ,(if (certified-mimo-splitk-bundle? b.splitk-bundle)
                                      (certified-mimo-splitk-bundle-coll-waves (:- b.splitk-bundle certified-mimo-splitk-bundle)) 0))
        (splitk-active-p-ex      . ,(if (certified-mimo-splitk-bundle? b.splitk-bundle)
                                      (certified-mimo-splitk-bundle-active-p-ex (:- b.splitk-bundle certified-mimo-splitk-bundle)) 1))
        (splitk-active-p-mid     . ,(if (certified-mimo-splitk-bundle? b.splitk-bundle)
                                      (certified-mimo-splitk-bundle-active-p-mid (:- b.splitk-bundle certified-mimo-splitk-bundle)) 1))
        (splitk-scratch-bytes    . ,(if (certified-mimo-splitk-bundle? b.splitk-bundle)
                                      (certified-mimo-splitk-bundle-scratch-bytes (:- b.splitk-bundle certified-mimo-splitk-bundle)) 0))
        (freed?                  . ,b.freed?)))))

(.def CertifiedSuper32AttentionBank.
  lib-slot: +gqa-certified-super32-lib-slot+
  .discover!: certified-super32-bank-discover!
  .free!: certified-super32-bank-free!
  .set-certificate!: certified-super32-bank-set-certificate!
  .set-org-anchors!: certified-super32-bank-set-org-anchors!
  .prepare-step!: certified-super32-bank-prepare-step!
  .with-rewriter: with-certified-super32-rewriter
  .stats: certified-super32-bank-stats)
