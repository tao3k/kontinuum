;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave D3 True-SMP Partitioned Topic Mesh, Wait-Free Affinity & MoE Expert
;;; Residency Routing Benchmark (`benchmarks/wave-d3-topic-mesh-bench.ss`,
;;; ADR-0073 §3.9 Laws 2, 4 & 5 / `REQ-ANIP-2/4/5`).

(import :tao3k/kontinuum/runtime/concurrency/topic-directory)

(export main)

(def (%now-us) => :flonum
  (fl* (time->seconds (current-time)) 1e6))

(def (%fmt1 (x : :flonum)) => :string
  (let* ((scaled (inexact->exact (round (fl* x 10.0))))
         (whole  (quotient scaled 10))
         (frac   (abs (remainder scaled 10))))
    (string-append (number->string whole) "." (number->string frac))))

(def (%bench-topic-mesh (n-nodes : :fixnum) (n-topics : :fixnum) (k-subs : :fixnum) (trials : :fixnum))
  (let* ((dir (new-topic-directory 16384))
         (t0  (%now-us)))
    ;; Distribute `n-topics` unique facts across `n-nodes` nodes + `k-subs` on `"HOT-FACT"`.
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n-topics)
        (let ((nid (string-append "node-" (number->string (fxremainder i n-nodes)))))
          (topic-directory-subscribe! dir nid (list (string-append "T-" (number->string i))) #f))
        (lp (fx+ i 1))))
    (let lp ((k 0 :- :fixnum))
      (when (fx< k k-subs)
        (topic-directory-subscribe! dir (string-append "node-" (number->string k)) '("HOT-FACT") #f)
        (lp (fx+ k 1))))
    (let* ((load-ms (fl/ (fl- (%now-us) t0) 1000.0))
           (th0 (%now-us))
           (hit-frames 0))
      (let lp ((t 0 :- :fixnum))
        (when (fx< t trials)
          (let ((tgts (topic-directory-targets dir '("HOT-FACT"))))
            (set! hit-frames (fx+ hit-frames (length tgts))))
          (lp (fx+ t 1))))
      (let* ((hit-us  (fl/ (fl- (%now-us) th0) (exact->inexact trials)))
             (blind-frames (fx* trials n-nodes))
             (frame-cut (fl/ (exact->inexact blind-frames) (exact->inexact (fxmax 1 hit-frames))))
             (tm0 (%now-us))
             (miss-n 0))
        (let lp ((t 0 :- :fixnum))
          (when (fx< t trials)
            (when (topic-directory-has-topic? dir "UNWATCHED-REMOTE")
              (set! miss-n (fx+ miss-n 1)))
            (lp (fx+ t 1))))
        (let ((miss-ns (fl/ (fl* (fl- (%now-us) tm0) 1000.0) (exact->inexact trials))))
          (unless (and (fx= hit-frames (fx* trials k-subs)) (fx= miss-n 0))
            (error "topic-mesh bench invariant failure"))
          (displayln "  [TOPIC-MESH nodes=" n-nodes " topics=" n-topics " subs=" k-subs "]"
                     " build=" (%fmt1 load-ms) "ms"
                     " | route=" (%fmt1 hit-us) "us"
                     " | miss_probe=" (%fmt1 miss-ns) "ns"
                     " | frames=" k-subs "/" n-nodes
                     " | frame_cut=" (%fmt1 frame-cut) "x"))))))

(def (%bench-affinity-and-moe (n-nodes : :fixnum) (n-prefixes : :fixnum))
  (let ((adir (new-affinity-directory 4096))
        (nids '()))
    ;; Populate 256-expert (Qwen4-35B-A3B) clustered hot bitmaps: 32 hot experts per node!
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n-nodes)
        (let* ((nid  (string-append "node-" (number->string i)))
               (base (fxremainder (fx* i 16) 256))
               (ids  (let elp ((e 0 :- :fixnum) (acc '()))
                       (if (fx>= e 32)
                         acc
                         (elp (fx+ e 1) (cons (fxremainder (fx+ base e) 256) acc))))))
          (worker-expert-bitmap-set! adir nid (expert-bitmap-from-ids ids 256))
          (set! nids (cons nid nids)))
        (lp (fx+ i 1))))
    (set! nids (reverse nids))
    (let lp ((p 0 :- :fixnum))
      (when (fx< p n-prefixes)
        (affinity-put! adir (string-append "c4:" (number->string p))
                       (string-append "node-" (number->string (fxremainder p n-nodes))) 1 32 "qwen4")
        (lp (fx+ p 1))))
    ;; Wait-free affinity lookup benchmark (50k reads).
    (let* ((iters 50000)
           (ta0 (%now-us))
           (hits 0))
      (let lp ((i 0 :- :fixnum))
        (when (fx< i iters)
          (when (affinity-lookup adir "c4:42" 1)
            (set! hits (fx+ hits 1)))
          (lp (fx+ i 1))))
      (let* ((aff-ns (fl/ (fl* (fl- (%now-us) ta0) 1000.0) (exact->inexact iters)))
             ;; MoE Top-8 expert-affinity routing vs round-robin across 500 requests (4 clusters).
             (n-reqs 500)
             (base-zero (lambda (_nid) 0.0))
             (cold-aff 0)
             (cold-rr  0)
             (te0 (%now-us)))
        (let lp ((r 0 :- :fixnum))
          (when (fx< r n-reqs)
            (let* ((cluster (fxand r 3))
                   (base    (fx* cluster 48))
                   (req-ids (list base (fx+ base 1) (fx+ base 2) (fx+ base 3)
                                  (fx+ base 4) (fx+ base 5) (fx+ base 6) (fx+ base 7)))
                   (req-bm  (expert-bitmap-from-ids req-ids 256))
                   (rr-nid  (string-append "node-" (number->string (fxremainder r n-nodes))))
                   (rr-bm   (:- (worker-expert-bitmap-ref adir rr-nid) :u32vector)))
              (set! cold-rr (fx+ cold-rr (expert-bitmap-cold-misses req-bm rr-bm)))
              (let-values (((_bn _sc cold _ov)
                            (select-expert-affinity-node adir nids req-bm 1.5 base-zero)))
                (set! cold-aff (fx+ cold-aff (:- cold :fixnum)))))
            (lp (fx+ r 1))))
        (let ((route-us (fl/ (fl- (%now-us) te0) (exact->inexact n-reqs))))
          (unless (fx= hits iters) (error "affinity hit mismatch"))
          (displayln "  [AFFINITY-MOE nodes=" n-nodes " E=256 Top-8]"
                     " aff_lookup=" (%fmt1 aff-ns) "ns"
                     " | moe_score=" (%fmt1 route-us) "us/req"
                     " | cold_rr=" cold-rr
                     " | cold_affinity=" cold-aff
                     " | cold_saved=" (fx- cold-rr cold-aff)))))))

(def (main . _args)
  (displayln "=== Kontinuum Wave D3 Topic Mesh & MoE Affinity Benchmark (procs="
             (##current-vm-processor-count) ") ===")
  (%bench-topic-mesh 16 4000 2 5000)
  (%bench-topic-mesh 64 10000 2 5000)
  (%bench-affinity-and-moe 16 2000)
  (displayln "=== WAVE_D3_TOPIC_MESH_BENCH_OK ==="))
