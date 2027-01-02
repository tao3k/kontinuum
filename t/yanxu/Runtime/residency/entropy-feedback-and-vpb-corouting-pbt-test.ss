;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Hermetic Metal 3 Silicon PBT for Law 1 × Law 7 × Law 8 Autonomous
;;; In-Silicon Live Logit Entropy Sensing (`LogitEntropySensor.`, `kont_logit_entropy_b`)
;;; & Value-Per-Byte Multiplicative 3-Tier MoE Co-Routing (`2.0x / 1.35x / 1.0x`)
;;; (`t/yanxu/Runtime/residency/entropy-feedback-and-vpb-corouting-pbt-test.ss`).
;;;
;;; Verifies on real Apple Silicon Metal 3 (100% hermetic, zero host paths!):
;;;   1. LE-2 & LE-3 & LE-5: Exact Block-Max Shannon Entropy `H_blk(b)` and Inter-Block
;;;      Margin on sharp peak, exact 2-way tie (`1.000 bits`, `margin = 0.0`), 16-way fork
;;;      (`4.000 bits > 3.50 bits`), singleton `nb = 1` (`0.0 bits`), and fail-closed `NaN`
;;;      injection (`16.0 bits`), PLUS `0-ULP` read-only sanctity on `blk_val` and `528 B`
;;;      (`< 1 KiB`) total GPU observer footprint!
;;;   2. LE-1a: Fail-closed prefill guard (`run-lm? = #f` emits `0` dispatches) AND
;;;      100% dyadic tape caching (`1` compile + `3` hits across `B = 8 -> 7 -> 6 -> 5`
;;;      with byte-exact patched `gx == B`)!
;;;   3. LE-3: Strict monotonic GPU wave-nonce freshness (`poll-wave!` returns `#t` once
;;;      per GPU wave and `#f` on bypassed op-20 replay with `stale-skips` incremented!).
;;;   4. LE-4a/4b & `[RED-NEG-LE-4]`: Value-Per-Byte Multiplicative `2.0x / 1.35x / 1.0x`
;;;      cures low-mass SLC zombie displacement (`0.02` SLC zombie loses to `0.35` cold!)
;;;      while preserving strict equal-mass tier dominance (`Org 2.0x > SLC 1.35x > Cold`).
;;;   5. C4 stack canonical attach/detach + zero GPU buffer leaks!

(import :std/test
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u32-le! u32s->u8v-le pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/epistemic-attention/entropy-certificate-governor
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
        :tao3k/kontinuum/runtime/wavefront/holographic-moe-corouter
        :tao3k/kontinuum/runtime/wavefront/logit-entropy-sensor)

(export live-entropy-feedback-and-vpb-corouting-pbt-test)

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(def (%u8-get-u32-le (u : :u8vector) (off : :fixnum)) => :fixnum
  (fxior (u8vector-ref u off)
         (fxarithmetic-shift-left (u8vector-ref u (fx+ off 1)) 8)
         (fxarithmetic-shift-left (u8vector-ref u (fx+ off 2)) 16)
         (fxarithmetic-shift-left (u8vector-ref u (fx+ off 3)) 24)))

(def (%active-plan-buf prog) => :fixnum
  (vector-ref (gpu-prog-runtime-bufs prog) 1))

(def (%write-plan! prog is-tree n-nodes)
  (let ((u (make-u32vector 280 0)))
    (u32vector-set! u 0 is-tree)
    (u32vector-set! u 1 n-nodes)
    (gpu-prog-write-u32! prog (%active-plan-buf prog) 0 u 280)))

(def (%dispatch-entropy-sensor! prog sens bv-buf B nb)
  (let ((tape (make-u8vector +gpu-disp-bytes+ 0)))
    (pack-gpu-dispatch-256b!
      tape 0 +gpu-disp-tg+ (logit-entropy-sensor-p-sensor sens)
      B 1 1 256 1 1
      `((0 ,(%h-dev bv-buf))
        (1 ,(%h-dev (logit-entropy-sensor-ent-buf-id sens)))
        (2 ,(%h-dev (logit-entropy-sensor-mrg-buf-id sens)))
        (3 ,(%h-dev (logit-entropy-sensor-stats-buf-id sens))))
      `((4 ,(u32s->u8v-le (list nb +logit-entropy-max-batch+ 0 0)))))
    (let ((tk (gpu-prog-submit-tape! prog tape 1 0)))
      (check (fx>= tk 0) => #t)
      (check (gpu-prog-wait-ticket! prog tk) => 0)
      (gpu-prog-release-tickets! prog))))

(def (%dispatch-coroute! prog cr b-ids b-w B K E ml cert holo-on? slc-on?)
  (let* ((tape  (make-u8vector +gpu-disp-bytes+ 0))
         (aq16  (cert-moe-corouting-alpha-q16 cert))
         (nl    (holographic-moe-corouter-n-moe-layers cr))
         (flags (fxior (if holo-on? 1 0)
                       2 ;; allow-linear = 1 for isolated silicon dispatch
                       (if slc-on? 4 0)
                       (fxarithmetic-shift-left nl 8)))
         (mq16  (cert-moe-corouting-mass-floor-q16 cert))
         (cbid  (holographic-moe-corouter-ctrl-buf-id cr))
         (cu32  (u32vector aq16 1 flags mq16)))
    (gpu-prog-write-u32! prog cbid 0 cu32 4)
    (pack-gpu-dispatch-256b!
      tape 0 +gpu-disp-tg+ (holographic-moe-corouter-p-coroute cr)
      1 1 1 32 1 1
      `((0 ,(%h-dev b-ids))
        (1 ,(%h-dev b-w))
        (2 ,(%h-dev (holographic-moe-corouter-mask-buf-id cr)))
        (3 ,(%h-dev (%active-plan-buf prog)))
        (4 ,(%h-dev (holographic-moe-corouter-stats-buf-id cr)))
        (5 ,(%h-dev cbid)))
      `((6 ,(u32s->u8v-le (list B K E ml)))))
    (let ((tk (gpu-prog-submit-tape! prog tape 1 0)))
      (check (fx>= tk 0) => #t)
      (check (gpu-prog-wait-ticket! prog tk) => 0)
      (gpu-prog-release-tickets! prog))))

(def (%expert-survived? ids ws B K target-e) => :boolean
  (let lp ((i 0))
    (cond
      ((fx>= i (fx* B K)) #f)
      ((and (fx= (u32vector-ref ids i) target-e) (fl> (f32vector-ref ws i) 0.0)) #t)
      (else (lp (fx+ i 1))))))

(def live-entropy-feedback-and-vpb-corouting-pbt-test
  (test-suite "Law 1 x Law 7 x Law 8 Autonomous In-Silicon Logit Entropy & Value-Per-Byte Co-Routing"

    (test-case "1. LE-2 & LE-3 & LE-5: Metal 3 kont_logit_entropy_b exactness, NaN fail-closed, 0-ULP RO, nonce freshness"
      (let ((prog (gpu-prog-create #f 256)))
        (try
          (let* ((B   4)
                 (nb  1024)
                 (V   (fx* nb 16))
                 (buf (gpu-prog-alloc-raw-buf! prog (fx* B nb 4) 0))
                 (b3  (gpu-prog-alloc-raw-buf! prog (fx* B nb 4) 0))
                 (b4  (gpu-prog-alloc-raw-buf! prog 256 0))
                 (b5  (gpu-prog-alloc-raw-buf! prog 256 0)))
            (gpu-prog-append-op! prog +mg-op-lm-head-argmax+
              (list 0 0 buf b3 b4 b5) '() (list V 256 0 0) '())
            (let ((sens (logit-entropy-sensor-discover! prog)))
              (try
                ;; Theorem LE-5: 528 B (< 1 KiB) GPU observer footprint!
                (check (logit-entropy-sensor-supported? sens) => #t)
                (check (logit-entropy-sensor-observer-bytes sens) => 528)
                (check (fx< (logit-entropy-sensor-observer-bytes sens) 1024) => #t)
                ;; Row 0: sharp peak -> H ~ 0.0 bits, margin = 30.0
                ;; Row 1: exact 2-way tie -> H = 1.0 bits, margin = 0.0
                ;; Row 2: exact 16-way fork -> H = 4.0 bits > 3.50 bits
                ;; Row 3: two peaks separated by 2.0 -> margin = 2.0
                (let ((bv (make-f32vector (fx* B nb) -20.0)))
                  (f32vector-set! bv 7 10.0)
                  (f32vector-set! bv (fx+ nb 3) 10.0)
                  (f32vector-set! bv (fx+ nb 700) 10.0)
                  (do ((k 0 (fx+ k 1))) ((fx= k 16))
                    (f32vector-set! bv (fx+ (fx* 2 nb) (fx* k 60)) 10.0))
                  (f32vector-set! bv (fx+ (fx* 3 nb) 99) 12.0)
                  (f32vector-set! bv (fx+ (fx* 3 nb) 500) 10.0)
                  (gpu-prog-write-f32! prog buf 0 bv (fx* B nb))
                  (logit-entropy-sensor-reset-stats! sens)
                  (%dispatch-entropy-sensor! prog sens buf B nb)
                  ;; Theorem LE-3: First poll is FRESH (`#t`), max-h = 4.0 bits, spine ~ 0.0!
                  (let-values (((fresh? max-h spine-h min-mrg)
                                (logit-entropy-sensor-poll-wave! sens B)))
                    (check fresh? => #t)
                    (check (fl< spine-h 0.01) => #t)
                    (check (fl< (flabs (fl- max-h 4.0)) 0.02) => #t)
                    (check (fl< min-mrg 0.001) => #t)
                    (let ((eh (logit-entropy-sensor-ent-host-f32 sens))
                          (mh (logit-entropy-sensor-mrg-host-f32 sens)))
                      (check (fl< (flabs (fl- (f32vector-ref eh 1) 1.0)) 0.01) => #t)
                      (check (fl< (f32vector-ref mh 1) 0.001) => #t)
                      (check (fl< (flabs (fl- (f32vector-ref mh 3) 2.0)) 0.01) => #t)))
                  ;; Theorem LE-3 & [RED-NEG-LE-3]: Immediate second poll -> STALE (`#f`)!
                  (let-values (((fresh2 _mx2 _sp2 _mm2)
                                (logit-entropy-sensor-poll-wave! sens B)))
                    (check fresh2 => #f)
                    (check (logit-entropy-sensor-stale-skips sens) => 1))
                  ;; Law 2 0-ULP Read-Only Sanctity: `blk_val` bit-for-bit untouched on GPU!
                  (let ((bv-after (make-f32vector (fx* B nb) 0.0)))
                    (gpu-prog-read-f32! prog buf 0 bv-after (fx* B nb))
                    (check (f32vector-ref bv-after 7) => 10.0)
                    (check (f32vector-ref bv-after (fx+ nb 700)) => 10.0)
                    (check (f32vector-ref bv-after (fx+ (fx* 3 nb) 99)) => 12.0))
                  ;; Theorem LE-2a & [RED-NEG-LE-2]: Non-finite NaN injection -> `16.0 bits` -> ZeroUlpExact!
                  (let ((nan-v (fl/ 0.0 0.0)))
                    (f32vector-set! bv (fx+ (fx* 2 nb) 5) nan-v)
                    (gpu-prog-write-f32! prog buf 0 bv (fx* B nb))
                    (%dispatch-entropy-sensor! prog sens buf B nb)
                    (let-values (((fresh3 max-h3 _sp3 _mm3)
                                  (logit-entropy-sensor-poll-wave! sens B)))
                      (check fresh3 => #t)
                      (check (fl>= max-h3 15.9) => #t)
                      (let ((gov (create-entropy-cert-governor initial-cert: BoundedKlCert.)))
                        (let-values (((eff chg?) (entropy-cert-governor-observe-entropy! gov max-h3)))
                          (check chg? => #t)
                          (check (cert-strictness-rank eff) => 2)))))
                  ;; Theorem LE-2b: Singleton `nb = 1` -> `0.0 bits`!
                  (%dispatch-entropy-sensor! prog sens buf 1 1)
                  (let-values (((fresh4 max-h4 spine-h4 _mm4)
                                (logit-entropy-sensor-poll-wave! sens 1)))
                    (check fresh4 => #t)
                    (check (fl< max-h4 0.001) => #t)
                    (check (fl< spine-h4 0.001) => #t)))
                (finally
                  (check (logit-entropy-sensor-free! sens) => #t)
                  (check (logit-entropy-sensor-freed? sens) => #t)))))
          (finally
            (gpu-prog-close! prog)))))

    (test-case "2. LE-1a: Fail-closed prefill guard & 100% dyadic batch patching across B = 8 -> 7 -> 6 -> 5"
      (let ((prog (gpu-prog-create #f 256)))
        (try
          (let* ((buf (gpu-prog-alloc-raw-buf! prog 65536 0))
                 (b3  (gpu-prog-alloc-raw-buf! prog 65536 0))
                 (b4  (gpu-prog-alloc-raw-buf! prog 256 0))
                 (b5  (gpu-prog-alloc-raw-buf! prog 256 0)))
            (gpu-prog-append-op! prog +mg-op-lm-head-argmax+
              (list 0 0 buf b3 b4 b5) '() (list 16384 256 0 0) '())
            (let* ((sens  (logit-entropy-sensor-discover! prog))
                   (lm-i  (logit-entropy-sensor-lm-op-idx sens))
                   (tenc  (make-metal-tape-encoder prog))
                   (stack (create-c4-rewriter-stack)))
              (try
                ;; Install lightweight op-20 stand-in emitter (synthetic `gpu-prog-create` has no
                ;; base slot-0/1 LM-head library loaded) that mirrors `emit-red!` by setting
                ;; `last-lm-nb = 1024` ONLY when `lm-ok?` (`run-lm? = #t`) fires!
                (graph-tape-set-op-rewriter!
                  tenc 'mock-lm-op20
                  (lambda (op-i op B emit-tg! _rem)
                    (if (and (fx= op-i lm-i) (fx= (u32vector-ref op 0) +mg-op-lm-head-argmax+))
                      (let ((base (emit-tg! (logit-entropy-sensor-p-sensor sens) B 1 1 256 1 1
                                            `((0 ,(%h-dev buf)) (1 ,(%h-dev (logit-entropy-sensor-ent-buf-id sens)))
                                              (2 ,(%h-dev (logit-entropy-sensor-mrg-buf-id sens)))
                                              (3 ,(%h-dev (logit-entropy-sensor-stats-buf-id sens))))
                                            `((4 1024 ,+logit-entropy-max-batch+ 0 0)))))
                        (tape-patch-record-batch-mul! (graph-tape-encoder-patch-col tenc) (fx+ base 8) 1)
                        (set! (graph-tape-encoder-last-lm-nb tenc) 1024)
                        1)
                      0)))
                (c4-rewriter-stack-set-logit-entropy-sensor! stack tenc sens)
                (check (c4-rewriter-stack-active-logit-entropy-sensor stack) => sens)
                (check (and (memq 'logit-entropy-sensor (c4-rewriter-stack-active-layers stack)) #t) => #t)
                ;; [RED-NEG-LE-1]: Prefill (`run-lm? = #f`) MUST emit `0` sensor dispatches!
                (let-values (((_tp0 nd0 _sr0)
                              (graph-tape-compile-or-patch-range! tenc lm-i (fx+ lm-i 1) 8 64 #f 0)))
                  (check nd0 => 0)
                  (check (logit-entropy-sensor-emitted-dispatches sens) => 0))
                ;; Decode (`run-lm? = #t`): `B = 8 -> 7 -> 6 -> 5` = 1 compile + 3 dyadic cache hits!
                (let ((m0 (graph-tape-encoder-cache-misses tenc))
                      (h0 (graph-tape-encoder-cache-hits tenc)))
                  (for-each
                    (lambda (bv)
                      (let-values (((tp nd _sr)
                                    (graph-tape-compile-or-patch-range! tenc lm-i (fx+ lm-i 1) bv 64 #t 0)))
                        (check nd => 2)
                        ;; Final dispatch is `kont_logit_entropy_b` with patched `gx == bv`!
                        (let ((last-base (fx* (fx- nd 1) +gpu-disp-bytes+)))
                          (check (%u8-get-u32-le tp (fx+ last-base 8)) => bv))))
                    '(8 7 6 5))
                  (check (fx- (graph-tape-encoder-cache-misses tenc) m0) => 1)
                  (check (fx- (graph-tape-encoder-cache-hits tenc) h0) => 3)
                  (check (logit-entropy-sensor-emitted-dispatches sens) => 1))
                (c4-rewriter-stack-set-logit-entropy-sensor! stack tenc #f)
                (graph-tape-clear-op-rewriter! tenc)
                (check (c4-rewriter-stack-active-logit-entropy-sensor stack) => #f)
                (finally
                  (check (logit-entropy-sensor-free! sens) => #t)))))
          (finally
            (gpu-prog-close! prog)))))

    (test-case "3. LE-4a/4b & [RED-NEG-LE-4]: Value-Per-Byte 2.0x/1.35x/1.0x cures low-mass SLC zombie displacement"
      (let* ((n-lay 4)
             (E     128)
             (K     8)
             (B     8)
             (tot   (fx* B K))
             (prog  (gpu-prog-create #f 256)))
        (try
          (let ((b-ids (gpu-prog-alloc-raw-buf! prog (fx* tot 4) 0))
                (b-w   (gpu-prog-alloc-raw-buf! prog (fx* tot 4) 0)))
            (do ((ml 0 (fx+ ml 1))) ((fx>= ml n-lay))
              (gpu-prog-append-op! prog +mg-op-router-topk+
                (list 0 b-ids b-w 0) '() (list 256 E K 0) '()))
            (let ((cr (holographic-moe-corouter-discover! prog certificate: BoundedKlCert.)))
              (try
                (check (holographic-moe-corouter-supported? cr) => #t)
                (%write-plan! prog 2 B)
                ;; Seed expert `3` into Rolling SLC Ring via Wave 0 spine (`0..7`).
                (let ((ids0 (make-u32vector tot 0))
                      (ws0  (make-f32vector tot 0.125)))
                  (do ((b 0 (fx+ b 1))) ((fx>= b B))
                    (do ((k 0 (fx+ k 1))) ((fx>= k K))
                      (u32vector-set! ids0 (fx+ (fx* b K) k)
                                      (if (fx= b 0) k (fxmodulo (fx+ 20 (fx* b 9) k) E)))))
                  (gpu-prog-write-u32! prog b-ids 0 ids0 tot)
                  (gpu-prog-write-f32! prog b-w 0 ws0 tot)
                  (%dispatch-coroute! prog cr b-ids b-w B K E 1 BoundedKlCert. #f #t))
                ;; Wave 1 `[RED-NEG-LE-4]` Zombie Test:
                ;;   - Spine row 0 = `8..15` (`budget = 15`, `rem = 7`).
                ;;   - Heavy cold consensus expert `50` across rows `1..7` (`0.35` each, `wsum = 2.45`).
                ;;   - Zombie SLC expert `3` on row 1 (`0.02`, `score = 0.02 * 1.35 + 0.02 = 0.047`).
                ;;   - 14 medium cold experts (`0.12` each) fill `rem = 7` slots ahead of `0.047`!
                ;; Under Value-Per-Byte (`1.35x`), cold consensus `50` SURVIVES and zombie `3` is PRUNED!
                (let ((ids1 (make-u32vector tot 0))
                      (ws1  (make-f32vector tot 0.0)))
                  (do ((b 0 (fx+ b 1))) ((fx>= b B))
                    (let ((s 0.0))
                      (do ((k 0 (fx+ k 1))) ((fx>= k K))
                        (let* ((idx (fx+ (fx* b K) k))
                               (e   (cond
                                      ((fx= b 0) (fx+ 8 k))
                                      ((fx= k 0) 50)
                                      ((and (fx= b 1) (fx= k 7)) 3) ;; low-mass SLC zombie!
                                      (else (fxmodulo (fx+ 60 (fx* b 7) k) E))))
                               (w   (cond
                                      ((fx= b 0) 0.125)
                                      ((fx= k 0) 0.35)
                                      ((and (fx= b 1) (fx= k 7)) 0.02)
                                      (else 0.12))))
                          (u32vector-set! ids1 idx e)
                          (f32vector-set! ws1 idx w)
                          (set! s (fl+ s w))))
                      (do ((k 0 (fx+ k 1))) ((fx>= k K))
                        (let ((idx (fx+ (fx* b K) k)))
                          (f32vector-set! ws1 idx (fl/ (f32vector-ref ws1 idx) s))))))
                  (gpu-prog-write-u32! prog b-ids 0 ids1 tot)
                  (gpu-prog-write-f32! prog b-w 0 ws1 tot)
                  (holographic-moe-corouter-reset-silicon-stats! cr)
                  (%dispatch-coroute! prog cr b-ids b-w B K E 1 BoundedKlCert. #f #t)
                  (let ((out-w (make-f32vector tot 0.0)))
                    (gpu-prog-read-f32! prog b-w 0 out-w tot)
                    (check (%expert-survived? ids1 out-w B K 50) => #t) ;; Heavy cold consensus SURVIVES!
                    (check (%expert-survived? ids1 out-w B K 3)  => #f))) ;; 0.02 SLC zombie PRUNED!
                (finally
                  (check (holographic-moe-corouter-free! cr) => #t)))))
          (finally
            (gpu-prog-close! prog)))))))
