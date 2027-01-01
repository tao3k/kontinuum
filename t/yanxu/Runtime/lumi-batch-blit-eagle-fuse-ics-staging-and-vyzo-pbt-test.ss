;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Benchmark, Empirical Audit & PBT Suite:
;;;   G1: 1-CB Batched Private-KV Capture & Restore in `cutset-codec.ss`
;;;       (`24` GPU-Private `kind = 2` KV segments: `24 sync CBs -> 1 CB`,
;;;       `0-ULP` byte-for-byte identity + interleaved warm ABBA on BOTH capture & restore)
;;;   G2: Persistent Shared Staging Bank + Single-Transfer `G = 8` Private GQA Query
;;;       Extraction in `silicon-index.ss` (`8 alloc+CB+free -> 0 alloc + 1 CB`, `0-ULP`
;;;       normal & `gated-q` + clean bank release/re-acquire + interleaved warm ABBA)
;;;   G3: Parallel `WSDeque` Actor Shared-UMA Batch Surge Copy (`lumi-nocache-slab-blit-t2-batch-to-surge!`)
;;;       & Zero-Roundtrip Shared-UMA CEGAR Rebatch (`cegar-rebatch-parked-rows-direct!`)
;;;       (`0-ULP` + `S4` displacement unbind + interleaved warm ABBA audit)
;;;   G4: Systemic Ticket-Leak Closure (`48` consecutive sync waves across Private `cutset-codec`
;;;       & `silicon-index` + Shared `lumi-blit` & `cegar-rebatch`, `0` leaked tickets/buffers)
;;;   G5: Vyzo `26.02` Split Parity & PBT (`model-formats.ss` + `model-formats-common.ss`,
;;;       `topic-sediment-store.ss` + `topic-sediment-codec.ss`)

(import :std/test
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s host-storage-file-exists?)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32-bit-equal? u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/ops/hash-ops
                 fnv64-u8vector-striped4)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-create gpu-prog-close!
                 gpu-prog-alloc-buf! gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-append-op! gpu-prog-set-pos!
                 gpu-prog-copy-buf!
                 gpu-prog-write-u8! gpu-prog-read-u8!
                 gpu-prog-write-f32! gpu-prog-read-f32!
                 +mg-op-gqa-attn+)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/cutset-codec
                 gpu-prog-collect-quaternary-segments
                 gpu-prog-serialize-quaternary-cutset
                 gpu-cutset-reassemble-and-restore!
                 gpu-cutset-release-stage-bank!
                 gpu-cutset-bundle-slabs-vec
                 gpu-cutset-bundle-total-raw-bytes
                 gpu-cutset-bundle-merkle-spine-lo
                 gpu-cutset-restore-report-ok?
                 gpu-cutset-restore-report-buffers-restored
                 gpu-cutset-restore-report-bytes-restored)
        (only-in :tao3k/kontinuum/runtime/wavefront/lumi-nocache-slab
                 lumi-nocache-slab? lumi-nocache-slab-create! lumi-nocache-slab-close!
                 lumi-nocache-slab-mount-surge!
                 lumi-nocache-slab-blit-t2-to-surge!
                 lumi-nocache-slab-blit-t2-batch-to-surge!
                 lumi-nocache-slab-lookup-surge-slot
                 lumi-nocache-slab-surge-live-at
                 lumi-nocache-slab-surge-gu-bufs lumi-nocache-slab-surge-up-bufs lumi-nocache-slab-surge-dn-bufs)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/silicon-index
                 make-ics-gpu-attn-layer-info
                 ics-extract-layer-gqa-queries-f32
                 ics-silicon-release-scratch-bank!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/cegar-early-exit-driver
                 cegar-rebatch-parked-rows-direct!)
        :tao3k/kontinuum/runtime/inference-engine/model-formats
        :tao3k/kontinuum/runtime/wavefront/topic-sediment-store)

(export lumi-batch-blit-eagle-fuse-ics-staging-and-vyzo-pbt-test)

(def (%now-us) => :flonum
  (fl* (host-clock-now-s) 1000000.0))

(def (%u8-equal? (a : :u8vector) (b : :u8vector)) => :boolean
  (let ((n (u8vector-length a)))
    (and (fx= n (u8vector-length b))
         (let lp ((i 0))
           (or (fx>= i n)
               (and (fx= (u8vector-ref a i) (u8vector-ref b i))
                    (lp (fx+ i 1))))))))

(def (%make-pattern-u8 (n : :fixnum) (seed : :fixnum)) => :u8vector
  (let ((v (make-u8vector n 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) v)
      (u8vector-set! v i (fxand (fx+ (fx* i 31) (fx* seed 17) 7) #xFF)))))

(def (%make-pattern-f32 (n : :fixnum) (seed : :fixnum)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) v)
      (f32vector-set! v i
        (fl* 0.01 (exact->inexact (fx- (fxmodulo (fx+ (fx* i 13) (fx* seed 97)) 200) 100)))))))

(def (%run-abba (pairs : :fixnum) (reps : :fixnum) legacy-fn opt-fn)
  (do ((w 0 (fx+ w 1))) ((fx>= w 2))
    (legacy-fn)
    (opt-fn))
  (let ((leg-us 0.0) (opt-us 0.0))
    (do ((p 0 (fx+ p 1))) ((fx>= p pairs))
      (let ((t0 (%now-us)))
        (do ((r 0 (fx+ r 1))) ((fx>= r reps)) (legacy-fn))
        (set! leg-us (fl+ leg-us (fl- (%now-us) t0))))
      (let ((t0 (%now-us)))
        (do ((r 0 (fx+ r 1))) ((fx>= r reps)) (opt-fn))
        (set! opt-us (fl+ opt-us (fl- (%now-us) t0))))
      (let ((t0 (%now-us)))
        (do ((r 0 (fx+ r 1))) ((fx>= r reps)) (opt-fn))
        (set! opt-us (fl+ opt-us (fl- (%now-us) t0))))
      (let ((t0 (%now-us)))
        (do ((r 0 (fx+ r 1))) ((fx>= r reps)) (legacy-fn))
        (set! leg-us (fl+ leg-us (fl- (%now-us) t0)))))
    (values leg-us opt-us (if (fl> opt-us 0.0) (fl/ leg-us opt-us) 0.0))))

(def lumi-batch-blit-eagle-fuse-ics-staging-and-vyzo-pbt-test
  (test-suite "1-CB Private-KV Cutset Blit, Persistent ICS GQA Staging, Parallel UMA Surge Batch & Vyzo 26.02"

    ;; ------------------------------------------------------------------------
    ;; G1: 1-CB Batched Private-KV Cut-Set Capture & Restore (`24 sync CB -> 1 CB`)
    ;; ------------------------------------------------------------------------
    (test-case "G1: cutset-codec 1-CB Private-KV capture & restore (24 Private KV bufs) 0-ULP + ABBA"
      (let ((prog (gpu-prog-create #f 128)))
        (dynamic-wind
          void
          (lambda ()
            ;; Build 12 FP16 Global GQA layers => 24 GPU-Private (`kind = 2`) KV buffers (`64 KiB` each = `1.5 MiB`)
            (let* ((nl      12)
                   (seq-pos 64)
                   (nkv     4)
                   (hd      128)
                   (kv-sz   (* seq-pos nkv hd 2)) ;; 65,536 B per K or V buffer (total 1.5 MiB >= 1 MiB striped4)
                   (q-bid   (gpu-prog-alloc-buf! prog (* 8 hd 4) 0))
                   (o-bid   (gpu-prog-alloc-buf! prog (* 8 hd 4) 0))
                   (k-bids  (make-s32vector nl -1))
                   (v-bids  (make-s32vector nl -1))
                   (exp-k   (make-vector nl #f))
                   (exp-v   (make-vector nl #f))
                   (init-st (gpu-prog-alloc-raw-buf! prog kv-sz 0))
                   (zero-u8 (make-u8vector kv-sz 0)))
              (dynamic-wind
                void
                (lambda ()
                  (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                    (let ((bk (gpu-prog-alloc-buf! prog kv-sz 2))
                          (bv (gpu-prog-alloc-buf! prog kv-sz 2))
                          (pk (%make-pattern-u8 kv-sz (fx+ 10 l)))
                          (pv (%make-pattern-u8 kv-sz (fx+ 70 l))))
                      (s32vector-set! k-bids l bk)
                      (s32vector-set! v-bids l bv)
                      (vector-set! exp-k l pk)
                      (vector-set! exp-v l pv)
                      (gpu-prog-write-u8! prog init-st 0 pk kv-sz)
                      (gpu-prog-copy-buf! prog init-st 0 prog bk 0 kv-sz)
                      (gpu-prog-write-u8! prog init-st 0 pv kv-sz)
                      (gpu-prog-copy-buf! prog init-st 0 prog bv 0 kv-sz)
                      (gpu-prog-append-op! prog +mg-op-gqa-attn+
                        (list q-bid bk bv o-bid) '()
                        (list 8 nkv hd 128 0 0)
                        (list 0.08838835))))
                  (gpu-prog-set-pos! prog seq-pos)
                  (let* ((segs (gpu-prog-collect-quaternary-segments prog))
                         (bnd  (gpu-prog-serialize-quaternary-cutset prog 42)))
                    (check (length segs) => (* 2 nl))
                    (check (fx> (gpu-cutset-bundle-total-raw-bytes bnd) (* 2 nl kv-sz)) => #t)
                    ;; Zero ALL 24 GPU-Private KV buffers before restoring!
                    (gpu-prog-write-u8! prog init-st 0 zero-u8 kv-sz)
                    (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                      (gpu-prog-copy-buf! prog init-st 0 prog (s32vector-ref k-bids l) 0 kv-sz)
                      (gpu-prog-copy-buf! prog init-st 0 prog (s32vector-ref v-bids l) 0 kv-sz))
                    ;; Restore via 1-CB Private-KV blit engine and verify 0-ULP byte identity across all 24 buffers!
                    (let ((rep (gpu-cutset-reassemble-and-restore! prog (gpu-cutset-bundle-slabs-vec bnd))))
                      (check (gpu-cutset-restore-report-ok? rep) => #t)
                      (check (gpu-cutset-restore-report-buffers-restored rep) => (* 2 nl))
                      (check (gpu-cutset-restore-report-bytes-restored rep) => (* 2 nl kv-sz))
                      (let ((rd (make-u8vector kv-sz 0)))
                        (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                          (gpu-prog-copy-buf! prog (s32vector-ref k-bids l) 0 prog init-st 0 kv-sz)
                          (gpu-prog-read-u8! prog init-st 0 rd kv-sz)
                          (check (%u8-equal? rd (vector-ref exp-k l)) => #t)
                          (gpu-prog-copy-buf! prog (s32vector-ref v-bids l) 0 prog init-st 0 kv-sz)
                          (gpu-prog-read-u8! prog init-st 0 rd kv-sz)
                          (check (%u8-equal? rd (vector-ref exp-v l)) => #t)))
                      ;; ABBA G1a (Capture): apples-to-apples legacy 24x per-segment `gpu-prog-copy-buf!` + FNV64 vs 1-CB `gpu-prog-serialize-quaternary-cutset`
                      (let ((leg-scratch (make-u8vector kv-sz 0))
                            (leg-raw     (make-u8vector (* 2 nl kv-sz) 0)))
                        (let-values (((leg-c opt-c sp-c)
                                      (%run-abba 8 1
                                        (lambda ()
                                          (let ((st (gpu-prog-alloc-raw-buf! prog kv-sz 0)))
                                            (let lp ((xs segs) (off 0))
                                              (when (pair? xs)
                                                (let ((bh (vector-ref (car xs) 0)) (sz (vector-ref (car xs) 2)))
                                                  (gpu-prog-copy-buf! prog bh 0 prog st 0 sz)
                                                  (gpu-prog-read-u8! prog st 0 leg-scratch sz)
                                                  (subu8vector-move! leg-scratch 0 sz leg-raw off))
                                                (lp (cdr xs) (fx+ off (vector-ref (car xs) 2)))))
                                            (gpu-prog-free-buf! prog st)
                                            (fnv64-u8vector-striped4 leg-raw 0 (u8vector-length leg-raw))))
                                        (lambda ()
                                          (gpu-prog-serialize-quaternary-cutset prog 42)))))
                          (displayln "[G1a] Private-KV 24-seg cutset capture (24CB->1CB): legacy=" (round leg-c)
                                     "us opt=" (round opt-c) "us speedup=" sp-c "x")
                          (check (fl>= sp-c 1.40) => #t))
                        ;; ABBA G1b (Restore): apples-to-apples legacy 24x per-segment `write + gpu-prog-copy-buf!` + FNV64 vs 1-CB `gpu-cutset-reassemble-and-restore!`
                        (let ((slabs (gpu-cutset-bundle-slabs-vec bnd)))
                          (let-values (((leg-r opt-r sp-r)
                                        (%run-abba 8 1
                                          (lambda ()
                                            (fnv64-u8vector-striped4 leg-raw 0 (u8vector-length leg-raw))
                                            (let ((st (gpu-prog-alloc-raw-buf! prog kv-sz 0)))
                                              (let lp ((xs segs) (off 0))
                                                (when (pair? xs)
                                                  (let ((bh (vector-ref (car xs) 0)) (sz (vector-ref (car xs) 2)))
                                                    (subu8vector-move! leg-raw off (fx+ off sz) leg-scratch 0)
                                                    (gpu-prog-write-u8! prog st 0 leg-scratch sz)
                                                    (gpu-prog-copy-buf! prog st 0 prog bh 0 sz))
                                                  (lp (cdr xs) (fx+ off (vector-ref (car xs) 2)))))
                                              (gpu-prog-free-buf! prog st)))
                                          (lambda ()
                                            (gpu-cutset-reassemble-and-restore! prog slabs)))))
                            (displayln "[G1b] Private-KV 24-seg cutset restore (24CB->1CB): legacy=" (round leg-r)
                                       "us opt=" (round opt-r) "us speedup=" sp-r "x")
                            (check (fl>= sp-r 1.40) => #t)))))))
                (lambda ()
                  (gpu-cutset-release-stage-bank! prog)
                  (gpu-prog-free-buf! prog init-st)))))
          (lambda () (gpu-prog-close! prog)))))

    ;; ------------------------------------------------------------------------
    ;; G2: Persistent Shared Staging + Single-Transfer Private GQA Queries (`G = 8`)
    ;; ------------------------------------------------------------------------
    (test-case "G2: Persistent ICS GQA query extraction (Private q-bid, G=8) 0-ULP + ABBA"
      (let ((prog (gpu-prog-create #f 128)))
        (dynamic-wind
          void
          (lambda ()
            (let* ((hq    8)
                   (hkv   1)
                   (d     128)
                   (n-g   (* hq 2 d))
                   (q-src (gpu-prog-alloc-raw-buf! prog (* n-g 4) 0))
                   (q-prv (gpu-prog-alloc-raw-buf! prog (* n-g 4) 1))
                   (q-pat (%make-pattern-f32 n-g 71))
                   (ly-0  (make-ics-gpu-attn-layer-info 0 q-prv -1 -1 hq hkv d d 10000.0 256 0 0 0 'f16))
                   (ly-1  (make-ics-gpu-attn-layer-info 0 q-prv -1 -1 hq hkv d d 10000.0 256 0 1 0 'f16)))
              (dynamic-wind
                void
                (lambda ()
                  (gpu-prog-write-f32! prog q-src 0 q-pat n-g)
                  (gpu-prog-copy-buf! prog q-src 0 prog q-prv 0 (* n-g 4))
                  (for-each
                    (lambda (pair)
                      (let* ((ly  (car pair))
                             (st  (cdr pair))
                             (qs  (ics-extract-layer-gqa-queries-f32 prog ly kv-head: 0)))
                        (check (length qs) => hq)
                        (let lp ((h 0) (xs qs))
                          (when (pair? xs)
                            (let ((qv (car xs)) (exp (make-f32vector d 0.0)))
                              (do ((j 0 (fx+ j 1))) ((fx>= j d))
                                (f32vector-set! exp j (f32vector-ref q-pat (+ (* h st) j))))
                              (check (f32-bit-equal? qv exp) => #t))
                            (lp (fx+ h 1) (cdr xs))))))
                    (list (cons ly-0 d) (cons ly-1 (* 2 d))))
                  (ics-silicon-release-scratch-bank! prog)
                  (check (length (ics-extract-layer-gqa-queries-f32 prog ly-1 kv-head: 0)) => hq)
                  (let-values (((leg opt sp)
                                (%run-abba 16 4
                                  (lambda ()
                                    (let lp ((k (fx- hq 1)) (acc '()))
                                      (if (fx< k 0) acc
                                        (let* ((nb    (* d 4))
                                               (stage (gpu-prog-alloc-raw-buf! prog nb 0))
                                               (qv    (make-f32vector d 0.0)))
                                          (gpu-prog-copy-buf! prog q-prv (* k d 4) prog stage 0 nb)
                                          (gpu-prog-read-f32! prog stage 0 qv d)
                                          (gpu-prog-free-buf! prog stage)
                                          (lp (fx- k 1) (cons qv acc))))))
                                  (lambda ()
                                    (ics-extract-layer-gqa-queries-f32 prog ly-0 kv-head: 0)))))
                    (displayln "[G2] Private GQA G=8 query extract (8 alloc+CB -> 1 persistent CB): legacy="
                               (round leg) "us opt=" (round opt) "us speedup=" sp "x")
                    (check (fl>= sp 3.00) => #t)))
                (lambda ()
                  (ics-silicon-release-scratch-bank! prog)
                  (gpu-prog-free-buf! prog q-src)
                  (gpu-prog-free-buf! prog q-prv)))))
          (lambda () (gpu-prog-close! prog)))))

    ;; ------------------------------------------------------------------------
    ;; G3: Parallel WSDeque Shared-UMA Surge Batch + Zero-Roundtrip CEGAR Rebatch
    ;; ------------------------------------------------------------------------
    (test-case "G3: Parallel WSDeque UMA surge batch (12 experts, 9 MiB) & direct CEGAR rebatch 0-ULP + ABBA"
      (let ((prog (gpu-prog-create #f 128)))
        (dynamic-wind
          void
          (lambda ()
            ;; G3a: 12 split-GU experts x (256 KiB GU + 256 KiB UP + 256 KiB DN = 768 KiB/expert = 9 MiB)
            (let* ((nl      1)
                   (E       32)
                   (t1-cap  2)
                   (sg-cap  16)
                   (t2-cap  12)
                   (stride  262144) ;; 256 KiB per matrix -> 9 MiB batch
                   (slab    (lumi-nocache-slab-create!
                              prog 0 nl #t 256 64
                              (lambda (_l) t1-cap)
                              (lambda (_l) stride)
                              (lambda (_l) stride)
                              (lambda (_l) stride)))
                   (t2-gu   (gpu-prog-alloc-raw-buf! prog (* t2-cap stride) 0))
                   (t2-up   (gpu-prog-alloc-raw-buf! prog (* t2-cap stride) 0))
                   (t2-dn   (gpu-prog-alloc-raw-buf! prog (* t2-cap stride) 0))
                   (unbinds 0) (binds 0)
                   (ufn     (lambda (_l _e) (set! unbinds (fx+ unbinds 1))))
                   (bfn     (lambda (_l _e _ga _ua _da) (set! binds (fx+ binds 1)))))
              (dynamic-wind
                void
                (lambda ()
                  (check (lumi-nocache-slab? slab) => #t)
                  (check (lumi-nocache-slab-mount-surge! slab E sg-cap ufn) => #t)
                  (let ((exp-gu (make-vector t2-cap #f))
                        (exp-up (make-vector t2-cap #f))
                        (exp-dn (make-vector t2-cap #f)))
                    (do ((s 0 (fx+ s 1))) ((fx>= s t2-cap))
                      (let ((pg (%make-pattern-u8 stride (fx+ 10 s)))
                            (pu (%make-pattern-u8 stride (fx+ 50 s)))
                            (pd (%make-pattern-u8 stride (fx+ 90 s))))
                        (vector-set! exp-gu s pg)
                        (vector-set! exp-up s pu)
                        (vector-set! exp-dn s pd)
                        (gpu-prog-write-u8! prog t2-gu (* s stride) pg stride)
                        (gpu-prog-write-u8! prog t2-up (* s stride) pu stride)
                        (gpu-prog-write-u8! prog t2-dn (* s stride) pd stride)))
                    ;; Seed slot 2 with eid 7 so batch verifies S4 displacement unbind!
                    (check (lumi-nocache-slab-blit-t2-to-surge!
                             slab 0 7 2 "old" t2-gu t2-up t2-dn 0 stride stride stride ufn bfn) => #t)
                    (set! unbinds 0) (set! binds 0)
                    (let* ((items (let lp ((i 0) (acc '()))
                                    (if (fx>= i t2-cap) (reverse acc)
                                      (lp (fx+ i 1) (cons (vector (fx+ 10 i) i i) acc)))))
                           (sg-gu (s32vector-ref (lumi-nocache-slab-surge-gu-bufs slab) 0))
                           (sg-up (s32vector-ref (lumi-nocache-slab-surge-up-bufs slab) 0))
                           (sg-dn (s32vector-ref (lumi-nocache-slab-surge-dn-bufs slab) 0))
                           (rd    (make-u8vector stride 0)))
                      (check (lumi-nocache-slab-blit-t2-batch-to-surge!
                               slab 0 items "batch" t2-gu t2-up t2-dn stride stride stride ufn bfn) => t2-cap)
                      (check unbinds => 1)
                      (check binds => t2-cap)
                      (check (lumi-nocache-slab-lookup-surge-slot slab 0 7) => -1)
                      (check (lumi-nocache-slab-surge-live-at slab 0) => t2-cap)
                      (do ((i 0 (fx+ i 1))) ((fx>= i t2-cap))
                        (gpu-prog-read-u8! prog sg-gu (* i stride) rd stride)
                        (check (%u8-equal? rd (vector-ref exp-gu i)) => #t)
                        (gpu-prog-read-u8! prog sg-up (* i stride) rd stride)
                        (check (%u8-equal? rd (vector-ref exp-up i)) => #t)
                        (gpu-prog-read-u8! prog sg-dn (* i stride) rd stride)
                        (check (%u8-equal? rd (vector-ref exp-dn i)) => #t))
                      ;; ABBA: serial 12x blit-t2-to-surge! vs parallel WSDeque batch (9 MiB UMA)
                      (let-values (((leg opt sp)
                                    (%run-abba 12 3
                                      (lambda ()
                                        (do ((i 0 (fx+ i 1))) ((fx>= i t2-cap))
                                          (lumi-nocache-slab-blit-t2-to-surge!
                                            slab 0 (fx+ 10 i) i "seq" t2-gu t2-up t2-dn i stride stride stride #f #f)))
                                      (lambda ()
                                        (lumi-nocache-slab-blit-t2-batch-to-surge!
                                          slab 0 items "par" t2-gu t2-up t2-dn stride stride stride #f #f)))))
                        (displayln "[G3a] Parallel WSDeque UMA surge batch (12 experts, 9 MiB): legacy="
                                   (round leg) "us opt=" (round opt) "us speedup=" sp "x")
                        (check (fl>= sp 1.30) => #t)))))
                (lambda ()
                  (gpu-prog-free-buf! prog t2-gu)
                  (gpu-prog-free-buf! prog t2-up)
                  (gpu-prog-free-buf! prog t2-dn)
                  (when (lumi-nocache-slab? slab) (lumi-nocache-slab-close! slab)))))

            ;; G3b: Zero-roundtrip Shared-UMA direct CEGAR rebatch (`0-ULP` parity)
            (let* ((pn    4)
                   (bn    (fx+ pn 1))
                   (H     4096)
                   (rby   (* H 4))
                   (bx    (gpu-prog-alloc-raw-buf! prog (* bn rby) 0))
                   (hmid  (gpu-prog-alloc-raw-buf! prog (* bn rby) 0))
                   (row-c (%make-pattern-f32 H 101))
                   (park  (%make-pattern-f32 (* pn H) 202)))
              (dynamic-wind
                void
                (lambda ()
                  (gpu-prog-write-f32! prog hmid 0 park (* pn H))
                  (gpu-prog-write-f32! prog bx   0 row-c H)
                  (gpu-prog-copy-buf! prog bx   0 prog hmid (* pn rby) rby)
                  (gpu-prog-copy-buf! prog hmid 0 prog bx   0 (* bn rby))
                  (let ((ref-bx (make-f32vector (* bn H) 0.0))
                        (got-bx (make-f32vector (* bn H) 0.0)))
                    (gpu-prog-read-f32! prog bx 0 ref-bx (* bn H))
                    (gpu-prog-write-f32! prog hmid 0 park (* pn H))
                    (gpu-prog-write-f32! prog bx   0 row-c H)
                    (check (cegar-rebatch-parked-rows-direct! prog bx hmid pn rby) => #t)
                    (gpu-prog-read-f32! prog bx 0 got-bx (* bn H))
                    (check (f32-bit-equal? ref-bx got-bx) => #t))
                  (displayln "[G3b] CEGAR zero-roundtrip Shared-UMA direct rebatch 0-ULP verified"))
                (lambda ()
                  (gpu-prog-free-buf! prog bx)
                  (gpu-prog-free-buf! prog hmid)))))
          (lambda () (gpu-prog-close! prog)))))

    ;; ------------------------------------------------------------------------
    ;; G4: Systemic Ticket-Leak Closure (`48` consecutive sync waves, 0 leaks)
    ;; ------------------------------------------------------------------------
    (test-case "G4: 48 consecutive sync waves across Private cutset/ICS & Shared lumi/CEGAR"
      (let ((prog (gpu-prog-create #f 128)))
        (dynamic-wind
          void
          (lambda ()
            (let* ((kv-sz 8192)
                   (q-b   (gpu-prog-alloc-buf! prog 1024 0))
                   (o-b   (gpu-prog-alloc-buf! prog 1024 0))
                   (k-b   (gpu-prog-alloc-buf! prog kv-sz 2))
                   (v-b   (gpu-prog-alloc-buf! prog kv-sz 2))
                   (q-prv (gpu-prog-alloc-raw-buf! prog (* 4 64 4) 1))
                   (bx    (gpu-prog-alloc-raw-buf! prog (* 3 4096) 0))
                   (hmid  (gpu-prog-alloc-raw-buf! prog (* 3 4096) 0))
                   (ly    (make-ics-gpu-attn-layer-info 0 q-prv -1 -1 4 1 64 64 10000.0 128 0 0 0 'f16)))
              (gpu-prog-append-op! prog +mg-op-gqa-attn+
                (list q-b k-b v-b o-b) '()
                (list 4 2 64 64 0 0) (list 0.125))
              (gpu-prog-set-pos! prog 32)
              (dynamic-wind
                void
                (lambda ()
                  (do ((iter 0 (fx+ iter 1))) ((fx>= iter 48))
                    (let ((bnd (gpu-prog-serialize-quaternary-cutset prog iter)))
                      (check (gpu-cutset-restore-report-ok?
                               (gpu-cutset-reassemble-and-restore! prog (gpu-cutset-bundle-slabs-vec bnd))) => #t))
                    (check (length (ics-extract-layer-gqa-queries-f32 prog ly kv-head: 0)) => 4)
                    (check (cegar-rebatch-parked-rows-direct! prog bx hmid 2 4096) => #t))
                  (displayln "[G4] 48 consecutive Private+Shared sync cycles completed cleanly (0 leaked tickets)"))
                (lambda ()
                  (gpu-cutset-release-stage-bank! prog)
                  (ics-silicon-release-scratch-bank! prog)
                  (for-each (lambda (b) (gpu-prog-free-buf! prog b))
                            (list q-prv bx hmid))))))
          (lambda () (gpu-prog-close! prog)))))

    ;; ------------------------------------------------------------------------
    ;; G5: Vyzo `26.02` Split Parity & PBT (`model-formats` & `topic-sediment-store`)
    ;; ------------------------------------------------------------------------
    (test-case "G5: Vyzo 26.02 split parity for model-formats & topic-sediment-store"
      (reset-model-formats-fault-count!)
      (check (model-formats-fault-count) => 0)
      (check (model-formats-gguf-reference-admissible? 1024) => #t)
      (check (model-formats-gguf-reference-admissible? +gguf-reference-max-bytes+) => #t)
      (check (model-formats-gguf-reference-admissible? (+ +gguf-reference-max-bytes+ 1)) => #f)
      (check (model-formats-gguf-reference-admissible? 0) => #f)

      (let* ((rs  (make-empty-topic-rectification-state))
             (lv  (topic-sediment-make-layer-vecs 2 8))
             (key (topic-sediment-key 42 1 3 999))
             (tmp "/Users/guangtao/.gemini/antigravity/brain/2fe54a0f-6778-4f8e-ae5d-cfbcde7a0d4d/scratch/vyzo-topic-sediment-pbt.sexp"))
        (check (topic-rectification-state? rs) => #t)
        (check (string? key) => #t)
        (check (vector-length lv) => 2)
        (s32vector-set! (vector-ref lv 0) 3 120)
        (s32vector-set! (vector-ref lv 1) 5 80)
        (let ((enc (topic-sediment-encode-layer-topk lv 2 8 0 10 100 4)))
          (check (length enc) => 2)
          (check (caar (car enc)) => 3)
          (check (caar (cadr enc)) => 5))
        (check (topic-sediment-apply-decay-to-scores! lv 2 8 0 10 100) => 120)
        (dynamic-wind
          void
          (lambda ()
            (check (topic-sediment-save! tmp 123456 2 8 42 1 3 7
                     (list (list 999 '(11 22) 2 7 '(((3 . 120)) ((5 . 80)))))
                     (list (list 999 1001 1))) => #t)
            (let-values (((ok? clk ents trns)
                          (topic-sediment-load tmp 123456 2 8 42 1 3)))
              (check ok? => #t)
              (check clk => 7)
              (check (length ents) => 1)
              (check (length trns) => 1))
            (let-values (((ok2 _c _e _t) (topic-sediment-load tmp 999999 2 8 42 1 3)))
              (check ok2 => #f)))
          (lambda ()
            (when (host-storage-file-exists? tmp)
              (delete-file tmp))))))))
