// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeConcurrencyTopicDirectoryObjectsSafety {
  requirement def TopicDirectoryObjectsReq {
    doc /* Lock-free CAS COW count-alist and assoc directory primitives with
         * fail-closed non-positive delta guard, zero-alloc absent-key identity,
         * canonical Yuanxu feature scope contract, and eager POO sealing. */
  }
  part def TopicDirectoryObjectsComponent {
    attribute sourcePath = "runtime/concurrency/features/topic-directory/objects.ss";
    attribute quintSpec  = "dev/proofs/quint/runtime_concurrency_topic_directory_objects_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/MultiIslandRouteAndFingerprintConvergenceSafety.lean";
    attribute zeroMutex  = true;
  }
}
