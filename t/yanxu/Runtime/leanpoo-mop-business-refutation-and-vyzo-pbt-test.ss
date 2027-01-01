;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal 3 ABBA, `[RED-NEG]` Refutation Witnesses, CLOS-MOP Wavefront
;;; Governance, and Vyzo `26.02` Split Parity PBT Suite
;;; (`t/yanxu/Runtime/leanpoo-mop-business-refutation-and-vyzo-pbt-test.ss`).
;;;
;;; Mirrors `dev/proofs/lean/BeyondTransformerEdvm/WavefrontBusinessInterfaceAndMopRefutationLaw.lean`
;;; (LeanPoo REV `a8cd4be`: `LeanPoo.Object.MOP` + `LeanPoo.Business.*`):
;;;   - G1 (R1): `[RED-NEG]` duplicate `(b, e)` WAW witness + CLOS-MOP dedup +
;;;              live Metal 3 `mg_moe_gu_slice_q4_0` + `mg_moe_down_slice_q4_0` `0-ULP` parity.
;;;   - G2 (R2): `[RED-NEG]` non-quiescent ticket veto (`:before`/`:after` CLOS qualifiers) +
;;;              executable `wavefront-monitor-enforce-trace` + `48 x 4` live Metal 3 cycles.
;;;   - G3 (R3): `[RED-NEG]` cross-layer `o_0 == q_1` RAW/WAR aliasing serial fallback
;;;              (`0-ULP` exact on live Metal 3) + disjoint `L = 8` global FP16 ABBA (`>= 3.0x`).
;;;   - G4 (Vyzo V1 & V2): `policy-device-async-{plan,sync}` + `temporal-scope-slot-{helpers,ops}`
;;;              export/struct-ABI/behavior parity.

(import :std/test
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s host-storage-call-with-output-file host-storage-delete-file
                 host-storage-file-exists? host-storage-create-directory*)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-port-write-subu8vector!)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32->u32-bits)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-batch-msl-library)
        :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/wavefront-dispatch-mop
        :tao3k/kontinuum/runtime/wavefront/per-expert-sliced-driver
        :tao3k/kontinuum/runtime/wavefront/routed-attention-driver
        :tao3k/kontinuum/runtime/residency/policy-device-async-plan
        :tao3k/kontinuum/runtime/residency/policy-device-async-sync
        :tao3k/kontinuum/runtime/wavefront/temporal-scope-slot-helpers
        :tao3k/kontinuum/runtime/wavefront/temporal-scope-slot-ops)

(export leanpoo-mop-business-refutation-and-vyzo-pbt-test)

(def (%make-f32-pattern (n : :fixnum) (seed : :fixnum)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) v)
      (let ((m (fx- (fxmodulo (fx+ (fx* i 17) seed) 23) 11)))
        (f32vector-set! v i (fl* 0.05 (exact->inexact m)))))))

(def (%make-fp16-u32-pattern (n-u32 : :fixnum) (seed : :fixnum)) => :u32vector
  (let ((v (make-u32vector n-u32 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n-u32) v)
      ;; Two deterministic finite FP16 lanes (`0x3400`=0.25 .. `0x3800`=0.5)
      (let* ((a (fx+ #x3400 (fx* (fxmodulo (fx+ i seed) 16) 32)))
             (b (fx+ #x3400 (fx* (fxmodulo (fx+ i (fx+ seed 5)) 16) 32))))
        (u32vector-set! v i (fxior a (fxarithmetic-shift-left b 16)))))))

(def (%make-synthetic-q4-0-u8 (nblks : :fixnum) (seed : :fixnum)) => :u8vector
  (let ((u (make-u8vector (fx* nblks 18) 0)))
    (do ((b 0 (fx+ b 1))) ((fx>= b nblks) u)
      (let ((off (fx* b 18))
            (v   (fxand (fx+ (fx* b 7) seed) 255)))
        ;; fp16 scale `0x3400` = 0.25 (little-endian `0x00 0x34`)
        (u8vector-set! u off #x00)
        (u8vector-set! u (fx+ off 1) #x34)
        (do ((j 2 (fx+ j 1))) ((fx>= j 18))
          (u8vector-set! u (fx+ off j) (fxand (fx+ v (fx* j 11)) 255)))))))

(def (%f32-slice-0ulp? (a : :f32vector) (b : :f32vector) (n : :fixnum)) => :boolean
  (let lp ((i 0))
    (cond
      ((fx>= i n) #t)
      ((fx= (f32->u32-bits (f32vector-ref a i))
            (f32->u32-bits (f32vector-ref b i)))
       (lp (fx+ i 1)))
      (else #f))))

(def (%f32-all-finite-and-nonzero? (v : :f32vector)) => :boolean
  (let ((n (f32vector-length v)) (nz? #f))
    (let lp ((i 0))
      (if (fx>= i n)
        nz?
        (let ((x (f32vector-ref v i)))
          (and (finite? x)
               (begin
                 (when (fl> (flabs x) 1e-9) (set! nz? #t))
                 (lp (fx+ i 1)))))))))

(def leanpoo-mop-business-refutation-and-vyzo-pbt-test
  (test-suite "LeanPoo REV a8cd4be CLOS-MOP + Business Refutation (R1/R2/R3) + Vyzo V1/V2"

    ;; ------------------------------------------------------------------------
    ;; G1 (R1): Duplicate-(b,e) WAW Refutation Witness + Live Metal 3 0-ULP
    ;; ------------------------------------------------------------------------
    (test-case "G1 (R1): [RED-NEG] duplicate-(b,e) WAW witness + CLOS-MOP dedup + live Metal 3 0-ULP"
      (reset-wavefront-dispatch-mop-stats!)
      (let* ((B 8) (K 4) (R 12) (H 512) (ff-e 1024)
             ;; Deliberately inject duplicate `(b, eid)` pairs: every token `b` routes
             ;; to `(b mod 6)` TWICE in slots k=0 and k=1, plus 2 distinct experts!
             (ids-u32 (make-u32vector (fx* B K) 0)))
        (do ((b 0 (fx+ b 1))) ((fx>= b B))
          (let ((dup-e (fxmodulo b 6)))
            (u32vector-set! ids-u32 (fx+ (fx* b K) 0) dup-e)
            (u32vector-set! ids-u32 (fx+ (fx* b K) 1) dup-e)
            (u32vector-set! ids-u32 (fx+ (fx* b K) 2) (fx+ 6 (fxmodulo b 6)))
            (u32vector-set! ids-u32 (fx+ (fx* b K) 3) (fx+ 6 (fxmodulo (fx+ b 1) 6)))))
        ;; 1. `[RED-NEG]`: unguarded base policy retains duplicate `(b, eid)` entries (WAW hazard!)
        (let-values (((raw-by _raw-es raw-sup)
                      (per-expert-sliced-group-routing-runs B K ids-u32 policy: WavefrontDispatchPolicy.)))
          (check raw-sup => 0)
          (let* ((ps0 (hash-get raw-by 0))
                 (bs0 (map (lambda (pk) (fxarithmetic-shift-right pk 8)) ps0)))
            (check (fx>= (length (filter (lambda (x) (fx= x 0)) bs0)) 2) => #t)))
        ;; 2. Certified R1 CLOS-MOP `SlicedMoeWavePolicy.` suppresses ALL 8 duplicate `(b, eid)` pairs!
        (let-values (((safe-by safe-es safe-sup)
                      (per-expert-sliced-group-routing-runs B K ids-u32)))
          (check safe-sup => B)
          (check (cdr (assq 'waw-dedup-suppressed (wavefront-dispatch-mop-stats))) => B)
          ;; Prove EVERY expert run has strictly unique token indices `b` (`0` WAW collisions!)
          (for-each
            (lambda (eid)
              (let ((seen-b (make-hash-table-eqv)))
                (for-each
                  (lambda (pk)
                    (let ((b (fxarithmetic-shift-right pk 8)))
                      (check (hash-key? seen-b b) => #f)
                      (hash-put! seen-b b #t)))
                  (hash-get safe-by eid))))
            safe-es)
          ;; 3. Execute R1-sanitized runs on LIVE Metal 3 (`mg_moe_gu_slice_q4_0` + `mg_moe_down_slice_q4_0`)
          ;;    and verify deterministic `0-ULP` bit-identity between concurrent-GU wave and serial baseline!
          (let* ((prog        (gpu-prog-create #f 128))
                 (scratch-dir (or (getenv "KONTINUUM_UMA_LEASE_DIR" #f) "/tmp/kont-r1-waw"))
                 (wpath       (string-append scratch-dir "/r1-waw-sliced-q4.bin"))
                 (gu-blks     (fx* (fx* 2 ff-e) (fxquotient H 32)))
                 (dn-blks     (fx* H (fxquotient ff-e 32)))
                 (gu-bytes    (fx* gu-blks 18))
                 (dn-bytes    (fx* dn-blks 18))
                 (align16k    (lambda (n) (fxand (fx+ n 16383) -16384)))
                 (gu-stride   (align16k gu-bytes))
                 (dn-stride   (align16k dn-bytes))
                 (tot-file    (fx* R (fx+ gu-stride dn-stride)))
                 (n-runs      (length safe-es))
                 (gu-wids     (make-vector n-runs -1))
                 (dn-wids     (make-vector n-runs -1)))
            (try
              (host-storage-create-directory* scratch-dir)
              (let ((blob (make-u8vector tot-file 0)))
                (do ((e 0 (fx+ e 1))) ((fx>= e R))
                  (let ((gu-u8 (%make-synthetic-q4-0-u8 gu-blks (fx+ e 1)))
                        (dn-u8 (%make-synthetic-q4-0-u8 dn-blks (fx+ e 40)))
                        (base  (fx* e (fx+ gu-stride dn-stride))))
                    (subu8vector-move! gu-u8 0 gu-bytes blob base)
                    (subu8vector-move! dn-u8 0 dn-bytes blob (fx+ base gu-stride))))
                (host-storage-call-with-output-file (list path: wpath create: 'maybe truncate: #t)
                  (lambda (p) (host-port-write-subu8vector! blob 0 tot-file p))))
              (check (fx>= (gpu-prog-load-library! prog 1 (compose-graph-batch-msl-library) 1) 0) => #t)
              (let* ((p-gu (gpu-prog-resolve-pso! prog 1 "mg_moe_gu_slice_q4_0" -1 0 0 0 0))
                     (p-dn (gpu-prog-resolve-pso! prog 1 "mg_moe_down_slice_q4_0" -1 0 0 0 0))
                     (b-hm (gpu-prog-alloc-raw-buf! prog (fx* B H 4) 0))
                     (b-ma (gpu-prog-alloc-raw-buf! prog (fx* B K ff-e 4) 0))
                     (b-tw (gpu-prog-alloc-raw-buf! prog (fx* B K 4) 0))
                     (b-ym (gpu-prog-alloc-raw-buf! prog (fx* B H 4) 0))
                     (b-pb (gpu-prog-alloc-raw-buf! prog (fx* 128 4) 0))
                     (pu32 (make-u32vector 128 0))
                     (runs '())
                     (off  16))
                (check (and (fx>= p-gu 0) (fx>= p-dn 0)) => #t)
                (gpu-prog-write-f32! prog b-hm 0 (%make-f32-pattern (fx* B H) 7) (fx* B H))
                (gpu-prog-write-f32! prog b-tw 0 (make-f32vector (fx* B K) 0.25) (fx* B K))
                (let lp ((es safe-es) (idx 0))
                  (when (pair? es)
                    (let* ((eid  (car es))
                           (ps   (reverse (hash-get safe-by eid)))
                           (cnt  (length ps))
                           (st   off)
                           (base (fx* eid (fx+ gu-stride dn-stride))))
                      (vector-set! gu-wids idx (gpu-prog-bind-file-slice! prog wpath base gu-bytes))
                      (vector-set! dn-wids idx (gpu-prog-bind-file-slice! prog wpath (fx+ base gu-stride) dn-bytes))
                      (for-each (lambda (pk) (u32vector-set! pu32 off pk) (set! off (fx+ off 1))) ps)
                      (set! runs (cons (vector eid st cnt) runs))
                      (lp (cdr es) (fx+ idx 1)))))
                (gpu-prog-write-u32! prog b-pb 0 pu32 off)
                (let* ((runs-ord (reverse runs))
                       (gx-gu    (fxquotient (fx+ ff-e 3) 4))
                       (gx-dn    (fxquotient (fx+ H 3) 4))
                       (h-hm     (bitwise-ior +dev-buf-device+ b-hm))
                       (h-ma     (bitwise-ior +dev-buf-device+ b-ma))
                       (h-tw     (bitwise-ior +dev-buf-device+ b-tw))
                       (h-ym     (bitwise-ior +dev-buf-device+ b-ym))
                       (h-pb     (bitwise-ior +dev-buf-device+ b-pb))
                       (t-ser    (make-u8vector (fx* 64 +dev-disp-bytes+) 0))
                       (t-con    (make-u8vector (fx* 64 +dev-disp-bytes+) 0))
                       (nd-s     (per-expert-sliced-pack-microwave-tape!
                                   t-ser 0 runs-ord gu-wids dn-wids p-gu p-dn gx-gu gx-dn
                                   B H ff-e K 0 h-hm h-ma h-tw h-ym h-pb concurrent-gu?: #f))
                       (nd-c     (per-expert-sliced-pack-microwave-tape!
                                   t-con 0 runs-ord gu-wids dn-wids p-gu p-dn gx-gu gx-dn
                                   B H ff-e K 0 h-hm h-ma h-tw h-ym h-pb concurrent-gu?: #t))
                       (out-s    (make-f32vector (fx* B H) 0.0))
                       (out-c    (make-f32vector (fx* B H) 0.0)))
                  (let ((tk1 (gpu-prog-submit-tape! prog t-ser nd-s 0)))
                    (check (gpu-prog-wait-ticket! prog tk1) => 0)
                    (gpu-prog-release-tickets! prog)
                    (gpu-prog-read-f32! prog b-ym 0 out-s (fx* B H)))
                  (let ((tk2 (gpu-prog-submit-tape! prog t-con nd-c 0)))
                    (check (gpu-prog-wait-ticket! prog tk2) => 0)
                    (gpu-prog-release-tickets! prog)
                    (gpu-prog-read-f32! prog b-ym 0 out-c (fx* B H)))
                  (check (%f32-all-finite-and-nonzero? out-s) => #t)
                  (check (%f32-slice-0ulp? out-s out-c (fx* B H)) => #t)
                  (displayln "G1_R1_WAW_DEDUP_LIVE_METAL: suppressed=" safe-sup
                             " runs=" n-runs " 0-ULP=OK")))
              (finally
                (gpu-prog-close! prog)
                (when (host-storage-file-exists? wpath)
                  (host-storage-delete-file wpath))))))))

    ;; ------------------------------------------------------------------------
    ;; G2 (R2): Non-Quiescent Ticket Veto + RuntimeMonitor + 48x4 Live Metal Cycles
    ;; ------------------------------------------------------------------------
    (test-case "G2 (R2): [RED-NEG] non-quiescent ticket veto + CLOS :before/:after + 192 live Metal cycles"
      (reset-wavefront-dispatch-mop-stats!)
      ;; `[RED-NEG]`: non-quiescent release (`async-in-flight = 1`) MUST be vetoed!
      (check (wavefront-quiescent-ticket-release? DeviceTicketWavePolicy. 1) => #f)
      (check (wavefront-quiescent-ticket-release? DeviceTicketWavePolicy. 0) => #t)
      (let ((st (wavefront-dispatch-mop-stats)))
        (check (cdr (assq 'non-quiescent-vetoes st)) => 1)
        (check (cdr (assq 'quiescent-releases st)) => 1)
        (check (cdr (assq 'mop-before-audits st)) => 2)
        (check (cdr (assq 'mop-after-audits st)) => 2))
      ;; Executable Business Monitor (`LeanPoo.Business.Monitor.enforceTrace` mirror)
      (let* ((cap 2)
             (decide-auth
               (lambda (s ev)
                 (let ((async (vector-ref s 0)) (ret (vector-ref s 1)))
                   (case ev
                     ((launch-b)   (fx< async 1))
                     ((wait-b)     (and (fx> async 0) (fx< ret cap)))
                     ((chunk-wait) (fx< ret cap))
                     ((release)    (wavefront-quiescent-ticket-release? DeviceTicketWavePolicy. async))
                     (else #f)))))
             (step-fn
               (lambda (s ev)
                 (let ((async (vector-ref s 0)) (ret (vector-ref s 1)))
                   (case ev
                     ((launch-b)   (vector (fx+ async 1) ret #f))
                     ((wait-b)     (vector (fx- async 1) (fx+ ret 1) #f))
                     ((chunk-wait) (vector async (fx+ ret 1) #f))
                     ((release)    (vector async 0 (fx> async 0)))
                     (else #f)))))
             ;; Adversarial stream tries premature `release` while `launch-b` is live,
             ;; AND tries overflowing `chunk-wait` past `cap = 2`!
             (stream '(launch-b release wait-b chunk-wait chunk-wait release launch-b release wait-b release)))
        (let-values (((sf acc rej)
                      (wavefront-monitor-enforce-trace decide-auth step-fn (vector 0 0 #f) stream)))
          (check (vector-ref sf 2) => #f)
          (check (fx<= (vector-ref sf 1) cap) => #t)
          (check (length rej) => 3)
          (check (fx+ (length acc) (length rej)) => (length stream))))
      ;; Live Metal 3 quiescent drain/release stress: `48 x 4 = 192` cycles
      (let ((prog (gpu-prog-create #f 128)))
        (try
          (let ((bid  (gpu-prog-alloc-buf! prog 1024 1))
                (tape (make-u8vector +dev-disp-bytes+ 0)))
            (check (fx>= bid 0) => #t)
            (do ((c 0 (fx+ c 1))) ((fx>= c 48))
              (do ((sub 0 (fx+ sub 1))) ((fx>= sub 4))
                (let ((tk (gpu-prog-submit-tape! prog tape 0 0)))
                  (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
                  (check (wavefront-quiescent-ticket-release?/fast DeviceTicketWavePolicy. 0) => #t)
                  (gpu-prog-release-tickets! prog))))
            (gpu-prog-free-buf! prog bid)
            (displayln "G2_R2_QUIESCENT_TICKET_MONITOR: 192 live Metal cycles + 3 adversarial vetoes OK"))
          (finally (gpu-prog-close! prog)))))

    ;; ------------------------------------------------------------------------
    ;; G3 (R3): Cross-Layer RAW/WAR Aliasing Fallback + Disjoint L=8 Live Metal ABBA
    ;; ------------------------------------------------------------------------
    (test-case "G3 (R3): [RED-NEG] cross-layer o_0==q_1 RAW/WAR serial fallback + disjoint L=8 ABBA >= 3.0x"
      (reset-wavefront-dispatch-mop-stats!)
      ;; 1. `[RED-NEG]` CLOS-MOP differential: `o_0 != o_1` (WAW ok) BUT `o_0 == q_1` (RAW/WAR race!)
      (let ((aliased-specs  (list (vector 10 1 2 3 4) (vector 20 10 12 13 14)))
            (disjoint-specs (list (vector 10 1 2 3 4) (vector 20 11 12 13 14))))
        (check (wavefront-admit-concurrent-routed-bank WavefrontDispatchPolicy. aliased-specs) => 'concurrent)
        (check (wavefront-admit-concurrent-routed-bank RoutedAttnWavePolicy. aliased-specs) => 'serial)
        (check (wavefront-admit-concurrent-routed-bank RoutedAttnWavePolicy. disjoint-specs) => 'concurrent)
        (check (cdr (assq 'raw-war-serial-fallbacks (wavefront-dispatch-mop-stats))) => 1))
      ;; 2. LIVE Metal 3 `o_0 == q_1` aliased 2-layer bank: `routed-attn-bank-exec-all-layers!`
      ;;    MUST automatically fall back to serial in-CB order and match sequential `L0 -> L1` to `0-ULP`!
      (let* ((prog (gpu-prog-create #f 128))
             (hq 8) (hkv 2) (d 128) (kcap 256) (seq 256)
             (kept '(0 2 5 7))
             (q-elems (fx* hq d))
             (kv-elems (fx* kcap hkv d))
             (kv-bytes (fx* kv-elems 2))
             (scale-u32 #x3DB504F3)
             (bank-alias #f))
        (try
          (let* ((q0 (gpu-prog-alloc-buf! prog (fx* q-elems 4) 1))
                 (k0 (gpu-prog-alloc-buf! prog kv-bytes 1))
                 (v0 (gpu-prog-alloc-buf! prog kv-bytes 1))
                 (o0 (gpu-prog-alloc-buf! prog (fx* q-elems 4) 1))
                 (k1 (gpu-prog-alloc-buf! prog kv-bytes 1))
                 (v1 (gpu-prog-alloc-buf! prog kv-bytes 1))
                 (o1 (gpu-prog-alloc-buf! prog (fx* q-elems 4) 1)))
            (gpu-prog-write-f32! prog q0 0 (%make-f32-pattern q-elems 3) q-elems)
            (gpu-prog-write-u32! prog k0 0 (%make-fp16-u32-pattern (fxquotient kv-bytes 4) 11) (fxquotient kv-bytes 4))
            (gpu-prog-write-u32! prog v0 0 (%make-fp16-u32-pattern (fxquotient kv-bytes 4) 31) (fxquotient kv-bytes 4))
            (gpu-prog-write-u32! prog k1 0 (%make-fp16-u32-pattern (fxquotient kv-bytes 4) 19) (fxquotient kv-bytes 4))
            (gpu-prog-write-u32! prog v1 0 (%make-fp16-u32-pattern (fxquotient kv-bytes 4) 41) (fxquotient kv-bytes 4))
            ;; Layer 0 writes `o0`; Layer 1 reads `o0` as its `Q` and writes distinct `o1` (`o0 != o1`, `o0 == q1`!)
            (gpu-prog-append-op! prog +mg-op-gqa-attn+ (list q0 k0 v0 o0) '() (list hq hkv d kcap 0 0) (list scale-u32))
            (gpu-prog-append-op! prog +mg-op-gqa-attn+ (list o0 k1 v1 o1) '() (list hq hkv d kcap 0 0) (list scale-u32))
            (set! bank-alias (routed-attn-bank-discover! prog routing-track: +six-law-track-star-causal-routed-top-m+))
            (let ((slots (routed-attn-bank-layers bank-alias))
                  (ref0 (make-f32vector q-elems 0.0))
                  (ref1 (make-f32vector q-elems 0.0))
                  (got0 (make-f32vector q-elems 0.0))
                  (got1 (make-f32vector q-elems 0.0)))
              (check (vector-length slots) => 2)
              (do ((l 0 (fx+ l 1))) ((fx>= l 2))
                (check (routed-attn-bank-stage-layer-route!
                         bank-alias (routed-attn-layer-slot-op-idx (vector-ref slots l)) seq kept observer-bytes: 128) => #t))
              ;; Sequential ground truth: L0 writes o0 (= q1), then L1 reads o0 and writes o1
              (routed-attn-bank-exec-layer! bank-alias 0)
              (routed-attn-bank-exec-layer! bank-alias 1)
              (gpu-prog-read-f32! prog o0 0 ref0 q-elems)
              (gpu-prog-read-f32! prog o1 0 ref1 q-elems)
              (check (%f32-all-finite-and-nonzero? ref1) => #t)
              ;; Zero o0 & o1, run 1-CB `exec-all-layers!` -> MUST trigger R3 serial fallback & 0-ULP match!
              (let ((z (make-f32vector q-elems 0.0)))
                (gpu-prog-write-f32! prog o0 0 z q-elems)
                (gpu-prog-write-f32! prog o1 0 z q-elems))
              (let ((fb-before (cdr (assq 'raw-war-serial-fallbacks (wavefront-dispatch-mop-stats)))))
                (let-values (((st _sk _ev n-exec _sv) (routed-attn-bank-exec-all-layers! bank-alias)))
                  (check st => 'routed-super32-silicon)
                  (check n-exec => 2)
                  (check (fx> (cdr (assq 'raw-war-serial-fallbacks (wavefront-dispatch-mop-stats))) fb-before) => #t)))
              (gpu-prog-read-f32! prog o0 0 got0 q-elems)
              (gpu-prog-read-f32! prog o1 0 got1 q-elems)
              (check (%f32-slice-0ulp? ref0 got0 q-elems) => #t)
              (check (%f32-slice-0ulp? ref1 got1 q-elems) => #t)
              (displayln "G3a_R3_RAW_WAR_ALIAS_FALLBACK: live Metal o_0==q_1 serial fallback 0-ULP=OK")))
          (finally
            (when bank-alias (routed-attn-bank-free! bank-alias))
            (gpu-prog-close! prog))))
      ;; 3. LIVE Metal 3 disjoint `L = 8` global FP16 ABBA (`8-CB sequential` vs `1-CB concurrent`)
      (let* ((prog (gpu-prog-create #f 128))
             (L 8) (hq 8) (hkv 2) (d 128) (kcap 256) (seq 256)
             (kept '(0 2 5 7))
             (q-elems (fx* hq d))
             (kv-elems (fx* kcap hkv d))
             (kv-bytes (fx* kv-elems 2))
             (scale-u32 #x3DB504F3)
             (o-bids (make-vector L -1))
             (bank #f))
        (try
          (do ((l 0 (fx+ l 1))) ((fx>= l L))
            (let ((qb (gpu-prog-alloc-buf! prog (fx* q-elems 4) 1))
                  (kb (gpu-prog-alloc-buf! prog kv-bytes 1))
                  (vb (gpu-prog-alloc-buf! prog kv-bytes 1))
                  (ob (gpu-prog-alloc-buf! prog (fx* q-elems 4) 1)))
              (vector-set! o-bids l ob)
              (gpu-prog-write-f32! prog qb 0 (%make-f32-pattern q-elems (fx+ l 1)) q-elems)
              (gpu-prog-write-u32! prog kb 0 (%make-fp16-u32-pattern (fxquotient kv-bytes 4) (fx+ l 10)) (fxquotient kv-bytes 4))
              (gpu-prog-write-u32! prog vb 0 (%make-fp16-u32-pattern (fxquotient kv-bytes 4) (fx+ l 30)) (fxquotient kv-bytes 4))
              (gpu-prog-append-op! prog +mg-op-gqa-attn+ (list qb kb vb ob) '() (list hq hkv d kcap 0 0) (list scale-u32))))
          (set! bank (routed-attn-bank-discover! prog routing-track: +six-law-track-star-causal-routed-top-m+))
          (let ((slots (routed-attn-bank-layers bank))
                (ref-outs (make-vector L #f)))
            (do ((l 0 (fx+ l 1))) ((fx>= l L))
              (check (routed-attn-bank-stage-layer-route!
                       bank (routed-attn-layer-slot-op-idx (vector-ref slots l)) seq kept observer-bytes: 128) => #t))
            ;; Warmup & reference capture
            (routed-attn-bank-exec-all-layers! bank)
            (do ((l 0 (fx+ l 1))) ((fx>= l L))
              (routed-attn-bank-exec-layer! bank l)
              (let ((v (make-f32vector q-elems 0.0)))
                (gpu-prog-read-f32! prog (vector-ref o-bids l) 0 v q-elems)
                (vector-set! ref-outs l v)))
            ;; ABBA timing (24 rounds each)
            (let* ((rounds 24)
                   (t0 (host-clock-now-s)))
              (do ((r 0 (fx+ r 1))) ((fx>= r rounds))
                (do ((l 0 (fx+ l 1))) ((fx>= l L))
                  (routed-attn-bank-exec-layer! bank l)))
              (let* ((t-seq (* (- (host-clock-now-s) t0) 1e6))
                     (t1    (host-clock-now-s)))
                (do ((r 0 (fx+ r 1))) ((fx>= r rounds))
                  (routed-attn-bank-exec-all-layers! bank))
                (let* ((t-conc (max 1.0 (* (- (host-clock-now-s) t1) 1e6)))
                       (sp     (/ t-seq t-conc)))
                  (do ((l 0 (fx+ l 1))) ((fx>= l L))
                    (let ((v (make-f32vector q-elems 0.0)))
                      (gpu-prog-read-f32! prog (vector-ref o-bids l) 0 v q-elems)
                      (check (%f32-slice-0ulp? (vector-ref ref-outs l) v q-elems) => #t)))
                  (displayln "G3b_R3_DISJOINT_L8_ABBA: seq=" (inexact->exact (round t-seq))
                             "us conc=" (inexact->exact (round t-conc))
                             "us speedup=" sp "x fast-cache-hits="
                             (cdr (assq 'fast-cache-hits (wavefront-dispatch-mop-stats)))
                             " (0-ULP=8192/8192)")
                  (check (fx> (cdr (assq 'fast-cache-hits (wavefront-dispatch-mop-stats))) 20) => #t)
                  (check (>= sp 3.0) => #t)))))
          (finally
            (when bank (routed-attn-bank-free! bank))
            (gpu-prog-close! prog)))))

    ;; ------------------------------------------------------------------------
    ;; G4 (Vyzo V1 & V2): Modular Split Export, Struct ABI & Behavior Parity
    ;; ------------------------------------------------------------------------
    (test-case "G4 (Vyzo V1 & V2): policy-device-async-{plan,sync} + temporal-scope-slot-{helpers,ops} parity"
      ;; V1: schedule verification + seal diff + 64-bit u32-collision-immune lease table
      (let-values (((ok? code rep) (verify-hetero-pingpong-policy-schedule 4 2 2 2)))
        (check ok? => #t)
        (check code => 200)
        (check (hash-get rep "total_waves") => 8)
        (check (hash-get rep "overlap_stages") => 7))
      (let-values (((sh div) (count-shared-sublayer-seals '#("a" "b" "c") '#("a" "b" "x") 3)))
        (check sh => 2)
        (check div => 2))
      (let* ((tbl  (make-metal-async-slot-lease-table))
             (x    (make-f32vector 16 1.0))
             (out  (make-f32vector 16 0.0))
             (dom0 77)
             (dom1 (+ (expt 2 32) 77)))
        (let-values (((s-ok? s-code _srep)
                      (lease-submit-policy-metal-async-ffn! tbl 0 x 2 8 8 0 dom0 "seal-a" dry-run?: #t)))
          (check s-ok? => #t)
          (check s-code => 200))
        ;; Cross-tenant u32-colliding await theft MUST be rejected (`403`)!
        (let-values (((t-ok? t-code trep)
                      (lease-await-policy-metal-async-ffn! tbl 0 out 2 8 dom1 "seal-a")))
          (check t-ok? => #f)
          (check t-code => 403)
          (check (hash-get trep "u32_domain_collided") => #t))
        ;; Rightful owner drains cleanly (`200`)!
        (let-values (((a-ok? a-code _arep)
                      (lease-await-policy-metal-async-ffn! tbl 0 out 2 8 dom0 "seal-a")))
          (check a-ok? => #t)
          (check a-code => 200))
        (check (close-metal-async-slot-lease-table! tbl) => #t))
      ;; V2: temporal-scope-slot-{helpers,ops}
      (let ((sv (temporal-scope-make-layer-score-vecs 2 8))
            (ov (temporal-scope-make-slot-owner-vecs 2 4))
            (oc (temporal-scope-make-layer-ht-vec 2 #f)))
        (temporal-scope-set-slot-owner-vecs! ov oc 0 1 "scope-alpha")
        (check (vector-ref (vector-ref ov 0) 1) => "scope-alpha")
        (check (hash-ref (vector-ref oc 0) "scope-alpha" 0) => 1)
        (temporal-scope-seed-footprint-layers! sv (vector '((3 . 5) (7 . 2)) '((1 . 4))) 2 8 2)
        (check (s32vector-ref (vector-ref sv 0) 3) => 10)
        (check (s32vector-ref (vector-ref sv 1) 1) => 8)
        (let-values (((h1 h2) (temporal-scope-reconcile-key-hashes 42 3 1 100 200 '((a . b)) '())))
          (check (and (fixnum? h1) (fixnum? h2) (fx> h1 0) (fx> h2 0)) => #t))
        (displayln "G4_VYZO_V1_V2_PARITY: policy-device-async & temporal-scope-slot OK")))))
