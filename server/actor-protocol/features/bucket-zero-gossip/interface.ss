;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(epistemic-plane +bucket-zero-gossip)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" BucketZeroGossipFeatureContract)
        (only-in "./objects.ss" EnableBucketZeroGossip))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableBucketZeroGossip
  contract: BucketZeroGossipFeatureContract)
