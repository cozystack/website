---
title: "Benchmarking thin block storage backends for SAN and local storage"
slug: "blockstor-block-storage-benchmarks"
date: 2026-12-09
author: "Andrei Kvapil"
description: "LVM, LVM-thin, QCOW2 over VDUSE and ZVOL benchmarked on ramdisk, HDD and NVMe: why Blockstor uses QCOW2 on a plain LV for shared SAN LUNs, and what that means for local storage."
images:
  - "cover-en.png"
article_types:
  - "tech-article"
topics:
  - "storage"
  - "kubernetes"
---


Companies often move to Cozystack from VMware, and almost all of them already own a storage array. Storage arrays come in two kinds:

- SAN: the array exports block devices over Fibre Channel or iSCSI. An administrator carves the array's capacity into logical disks and assigns them to servers. Such a logical disk is called a LUN (short for Logical Unit Number), and a server sees it as an ordinary local disk.
- NAS: the array exposes storage as a file system that servers mount over the network, most often NFS. A server sees its share as an ordinary POSIX-compatible file system where it can create directories and files.

This post is about SAN, and about how to build a universal storage driver for Kubernetes that works with any array. Such a driver has to place volumes on a shared LUN, that is, a single logical disk attached to every node of the cluster at once. It also has to support thin provisioning, where a disk takes up only as much space on the array as has been written to it, not its full declared size from day one.

![](cover-en.png)

In VMware, the usual approach is to attach one large LUN from the array to all hosts and format it with VMFS, a cluster file system. Virtual machine disks are files on it, and any host can work with them, so a running VM can move from one host to another. This is called live migration. The disks are thin: a 100 GB disk with 10 GB written to it takes about 10 GB on the array, not the full 100. There are also snapshots, saved states of a disk that you can roll back to or use to make a copy of the VM.

Cozystack is an open source platform for building clouds on top of Kubernetes. We started it at Ænix, later donated it to the CNCF, and now develop it as a fully independent project. People who are thinking about moving from VMware to Cozystack often ask whether they can keep using the array they already bought the same way as before: with thin disks, snapshots, and live migration. In this post, I'll explain how we're building this in Blockstor, our new project, and walk through the performance tests of each backend in detail.

## How storage arrays are usually attached to Kubernetes

In Kubernetes, a CSI driver usually creates disks for pods and virtual machines. For storage arrays, people usually consider two options, and both have drawbacks.

The first option is a CSI driver from the array vendor. It talks to the array's API and creates a separate LUN for every volume. This works, but not every array has such a driver, many of them come with their own limitations, and security teams are often reluctant to give a Kubernetes cluster control over the array.

The second option is to attach one shared LUN to all nodes and slice it into volumes with LVM, the standard Linux volume manager, which supports distributed locking and can run in cluster mode. Some CSI drivers support this setup, for example [csi-sanlock-lvm](https://github.com/aleofreddi/csi-sanlock-lvm). Each volume becomes a logical volume (LV) inside a shared volume group (VG). This works with any array, but it uses thick provisioning: the array allocates space for the whole volume up front, even if nothing has been written to it yet. Classic LVM does have snapshots, but in practice they hurt performance so badly that many systems, such as LINSTOR and Proxmox, don't let you use them at all. Snapshots on a shared LUN need real thin provisioning, and today that exists almost only in proprietary products like VMFS.

Classic thin-provisioned storage for virtual machines usually solves this with a shared file system. It's either a file system that a NAS serves over the network and that every node mounts (most often NFS), or a cluster file system on a shared LUN, such as GFS2 or OCFS2. VM disks are files in the QCOW2 format inside that shared file system. QCOW2 is the QEMU disk image format, and it supports snapshots and thin provisioning. In practice, though, people often avoid QCOW2 because of noticeable performance problems.

My earlier research showed, however, that if you write QCOW2 directly to a block device, without a file system, it runs about as fast as local LVM-thin and ZFS, and in some tests even faster. Combined with clustered LVM, the same approach works on a shared LUN, which brings thin provisioning to it as well.

oVirt has used this approach for a long time. Its agent, VDSM, also puts LVM on the shared LUN, but it stores each VM disk inside an LV as a QCOW2 image, with no file system in between. QCOW2 keeps track of which blocks are in use, so the image takes up only as much space as has been written to it, and oVirt extends the LV ahead of time as the image grows. For snapshots, oVirt uses [external snapshots](https://wiki.libvirt.org/I_created_an_external_snapshot_but_libvirt_will_not_let_me_delete_or_revert_to_it.html) rather than internal ones: instead of writing the snapshot into the same QCOW2 image, it creates a new image that refers to the previous one. Libvirt and QEMU support this mode out of the box. So in this setup, thin provisioning and snapshots come from the QCOW2 format itself, not from the array or a file system. That's why it works with any array that can be attached to all nodes, and it needs neither a cluster file system nor a vendor driver.

You can't carry this setup over to Kubernetes as is. In oVirt, libvirt manages the disks. It runs as a system daemon, starts the virtual machines, and serves the QCOW2 disks attached to them. In Kubernetes, storage is the CSI driver's job, and the driver has to hand a ready block device to any consumer: a virtual machine, a file system inside a pod, or an application that works with the raw disk.

## The LVM + QCOW2 design from our 2023 research

In 2023, I worked with the Deckhouse team on finding a stack for this kind of storage and described the search in [LVM + QCOW2: creating a perfect CSI driver for shared SAN in Kubernetes](https://blog.deckhouse.io/lvm-qcow2-creating-a-perfect-csi-driver-for-shared-san-in-kubernetes-81455201590e). We ruled out the cluster file systems GFS2 and OCFS2: they limit a cluster to 32 nodes, need the DLM lock manager on top of Corosync, and add an extra layer that slows I/O down. Snapshots in plain LVM and LVM-thin noticeably slowed I/O in our tests.

We settled on a design similar to oVirt's. Plain LVM slices the shared LUN into volumes, QCOW2 on top of them provides thin disks and snapshots, and qemu-storage-daemon opens the image and exposes it to the system as an ordinary block device through VDUSE. VDUSE is a Linux kernel mechanism that lets an ordinary userspace process serve a block device.

qemu-storage-daemon (QSD) is QEMU with only the storage features left in and virtualization taken out. Kubernetes can then hand the resulting block device to pods and virtual machines.

## Why we're building this design into Blockstor

I've now decided to implement this design in Blockstor, an open source control plane for storage built on LVM and ZFS with DRBD replication. We started Blockstor for Cozystack: for several years, LINSTOR did this job in the platform, and running it in production left us with a long list of complaints.

Blockstor started as an attempt to reimplement LINSTOR's functionality in a form that feels native to Kubernetes: fully asynchronous, built on controller-runtime, with configuration stored in CRDs. The result is a clean-room implementation written from scratch in Go. Blockstor serves the same REST API as LINSTOR, so the linstor CLI, linstor-csi, and piraeus-operator work with it unchanged. We covered this in more detail in [Blockstor: LINSTOR-compatible storage for Kubernetes](https://cozystack.io/blog/2026/08/blockstor-linstor-compatible-storage-for-kubernetes/).

Unlike LINSTOR, Blockstor lets us add our own storage backends. That made LVM + QCOW2 the first candidate for a new supported storage type, alongside DRBD, LVM, and ZFS.

## The two questions behind this post

Before starting the implementation, we wanted answers to two questions that our earlier benchmarks didn't cover.

- For SAN. QCOW2 needs a separate qemu-storage-daemon process for every attached volume. That's one more component to look after, extra latency on every request, and extra memory. In theory, you could avoid it by giving each volume its own thin pool or its own ZFS pool. We needed to find out whether that option is viable and how it compares with QCOW2.
- For local storage. Today, Cozystack keeps volumes on the nodes' local disks, and DRBD replicates them between nodes. Underneath DRBD sits classic ZFS or LVM. The question is this: if we build the new QCOW2 + LVM design for shared storage, does it make sense to reuse the same approach for local storage on top of DRBD? It does if QCOW2 + DRBD + LVM gives us something that DRBD on ZFS or LVM-thin doesn't: speed, lower CPU usage, or more convenient snapshots.

To answer both questions, we ran the same set of tests on three different kinds of media. For the shared LUN, we compared the four stacks shown in Figure 1.

![Four stacks for a shared LUN](image2.png "Figure 1. The four stacks for a shared LUN that we compared. In the QCOW2 stack, requests pass through the qemu-storage-daemon process; in the other stacks, the kernel handles them from start to finish.")

## Test setup and methodology

We ran all measurements on a single physical node: Intel Xeon W-2295 (18 cores, 36 threads), 188 GB of RAM, Talos Linux with kernel 6.18, DRBD 9.3, ZFS 2.4, and QEMU 8.2.

- QCOW2 is served by qemu-storage-daemon through a vduse-blk export with 4 queues, cache.direct=on, aio=native, and a 64K cluster size. The image is written directly to the LV, with no file system.
- LVM-thin is a thin pool with default settings and a volume inside it.
- ZVOL uses thick provisioning, volblocksize=16K, ashift=12, an ARC cache capped at 16 GB, and default settings otherwise.
- DRBD is only needed for the second question, about local storage. It runs with a single replica and no network, because we wanted to see the overhead of DRBD itself, not of the network.

The tests are the same eight as in our previous articles: 4 KB random writes at queue depth 1 with fsync, at queue depth 128, and in 4 jobs at depth 128, sequential writes in 4 MB blocks, and the same set for reads. The load came from fio (Flexible I/O Tester), the standard tool for disk load testing on Linux. It ran with the libaio engine and direct=1, which bypasses the page cache, and each test lasted 60 seconds.

There are three kinds of media, and each one answers its own question:

- ramdisk: a file in tmpfs behind a loop device, with 30 GB volumes. This "disk" responds almost instantly, so it shows how much the stack itself adds.
- HDD: a 16 TB Seagate Exos, with 100 GB volumes. Every extra operation on it costs milliseconds, which makes it easy to see how snapshots slow things down.
- NVMe: a Samsung PM9A3. The node had no free NVMe drive, so we used a file on the system disk's xfs behind a loop device with direct-io, with 20 GB volumes. The baseline is the same loop device without a stack.

Before the first test, we filled every volume completely with incompressible data. We calculated CPU usage by taking the whole node's load during the test, subtracting the background load, and dividing by the number of operations. That figure includes fio itself.

### What the numbers in the charts and tables mean

The main metric in these benchmarks is IOPS, the number of I/O operations the storage completes per second: the more, the faster the storage. We measured operations in 4 KB blocks, a typical size for a random operation in a database or in a virtual machine's file system.

Queue depth (QD) shows how many requests a program sends at once without waiting for a reply. At QD1, it sends the next request only after it gets the reply to the previous one. A database that commits transactions one after another works this way, and here the latency of a single request decides everything. At QD128, up to 128 requests are in flight at once, which is how a busy virtual machine or many clients at the same time load a disk. The 4 × QD128 test runs four such jobs and shows the stack's ceiling.

fsync is the command "wait until the data is actually on disk". Databases call it on every commit, so the "write + fsync at QD1" test comes closest to how many commits per second a database can make in a single thread.

Latency is the time a single operation takes. We give it in microseconds (µs, a millionth of a second) or milliseconds (ms, a thousandth), and lower is better. Besides average latency, we looked at p99, the 99th percentile: 99 requests out of 100 complete faster than this value, and one takes longer. The average can look fine while p99 reveals rare slow requests that users notice as stalls. p99.99 means the same for one request in ten thousand.

To compare stacks across different hardware, we also ran every test on the bare medium without a stack and counted that result as 100%. If a stack scores 80%, it takes away a fifth of the medium's performance.

We give CPU usage as CPU time per I/O operation, in microseconds. This number is easy to multiply by IOPS: 30 µs per operation at 100,000 operations per second adds up to 3 seconds of CPU time every second, or three fully busy cores.

Baselines, IOPS of the bare device:

| Test | ramdisk | NVMe |
|---|---|---|
| write 4K, QD1 + fsync | 30K | 13.4K |
| write 4K, QD128 | 231K | 112.9K |
| write 4K, 4 × QD128 | 279K | 104.6K |
| read 4K, QD1 | 54K | 10.6K |
| read 4K, QD128 | 232K | 236.5K |
| read 4K, 4 × QD128 | 276K | 284.5K |

We've [published the raw fio results](https://gist.github.com/kvaps/48fe89bb2ac27c7258d9482ae5591192), the CPU load data, and the test script separately.

The measurements have limits: there was one node, we measured each data point once, DRBD ran without a network, and the NVMe drive was attached through a loop device. Absolute numbers will differ on your hardware, so compare the stacks with each other rather than with your own results.

## Storage backend overhead

![Stack performance on ramdisk](image1.png "Figure 2. Stack performance on ramdisk as a percentage of the bare device. The ramdisk responds almost instantly, so the chart shows only what the stack itself adds.")

Plain LVM without a thin pool costs almost nothing: 83–94% of the bare device. It only remaps block addresses and does nothing else, so it serves as the reference point for the other stacks.

All three formats that keep their own metadata (LVM-thin, QCOW2, and ZFS) drop equally hard on writes with fsync, keeping only 12–14% of the bare device. On every fsync, they have to write not only the data but also their metadata. For a thin pool, that's the tables recording where each block lives; for QCOW2, the L2 and refcount tables; for ZFS, the transaction group. For a database that commits in a single thread, this means it will run several times slower on any of these formats than on plain LVM. On the ramdisk, that's about 25,000 synchronous writes per second for LVM and about 4,000 for the rest. On a real disk the gap is smaller, because the disk itself is slower, but it doesn't go away: on NVMe, LVM-thin keeps 65% of the bare device, QCOW2 25%, and ZVOL 18%.

In the other tests, LVM-thin beats the other two formats, with 65–76% of the bare device on both writes and reads.

QCOW2 sends every request to the qemu-storage-daemon process and back: from the kernel through VDUSE into the process, and from there back into the kernel and on to the disk. This path adds about 75–80 µs to every request. The ramdisk answers in 15–20 µs, so here the overhead is several times larger than the request itself, and single-queue reads keep only 18% of the bare device. On a real array, a request over the storage network already takes 200–500 µs, and by our estimate the same 75 µs would slow single requests down by 15–35%. Under parallel load the overhead matters much less: on the ramdisk, QCOW2 already reaches 62% on 4 × QD128 reads. For a virtual machine on an array, this means that programs waiting for every disk reply will get 15–35% slower, while workloads with many parallel requests will feel it less.

ZVOL is the weakest on writes: 19% of the bare device at queue depth 128 and 42% with four jobs, and it uses the most CPU per write (more on that below). Parallel reads on ZVOL, on the other hand, come close to the bare device at 90%, so it suits read-heavy workloads well.

## Latency

![Stack latency on ramdisk](image4.png "Figure 3. Stack latency on ramdisk. The bottom chart uses a logarithmic scale: each division is ten times larger than the previous one.")

A write + fsync cycle takes 40 µs on LVM and 250–277 µs on all three formats with metadata. That's how long a database waits for each commit to be confirmed if the disk is as fast as a ramdisk.

Single-queue reads on LVM-thin are almost as fast as on LVM: 26 µs versus 21 µs. On QCOW2 and ZVOL they take about 104–107 µs, four to five times longer. QCOW2 spends the time on the trip through userspace, and ZVOL on ZFS's internal task queues. A program that reads data one block at a time and waits for every reply will read several times slower on these two stacks than on LVM. On a real array the difference will be smaller, because the request itself takes longer there.

ZVOL has the worst rare slow requests. Its p99 write latency under load is 148 ms: one write in a hundred waits 148 ms or longer. These are the pauses when ZFS flushes the accumulated transaction group to disk. Inside a virtual machine, they look like stalls of a tenth of a second or more: the application freezes from time to time, even though the disk's average numbers look good.

QCOW2's p99 write latency is 40 times lower, at 3.7 ms. It does have rare outliers on reads, though: p99.99 for single-queue reads, one read in ten thousand, takes 5.9 ms, compared with 0.2 ms on LVM. Most likely, at those moments the qemu-storage-daemon process is waiting for the kernel scheduler to give it a CPU. An ordinary application won't notice these outliers, but latency-sensitive systems should keep them in mind.

## CPU and memory

![CPU time per I/O operation](image9.png "Figure 4. CPU time per I/O operation on ramdisk, with all stacks running under DRBD. For ZVOL, this figure includes the work of the ARC cache.")

We measured CPU usage in a separate run where all stacks ran under DRBD. DRBD adds CPU work to every stack: one write on LVM takes 13 µs of CPU time without DRBD and 32 µs with it, and 21 µs and 38 µs respectively on LVM-thin. The added cost is roughly the same, 17–19 µs per write, so these numbers are fine for comparing the stacks with each other.

Per write, LVM spends 32 µs of CPU time, LVM-thin 38 µs, and QCOW2 31 µs, which is nearly the same. Since QCOW2 under DRBD spends as much CPU time per write as plain LVM under DRBD, the path through VDUSE and qemu-storage-daemon adds little to it. ZVOL spends 161 µs per write, five times more than the rest.

To see how many cores that is, multiply these numbers by the operation count. At 100,000 writes per second, LVM, LVM-thin, and QCOW2 would take 3–4 cores, and ZVOL about 16. Our run matched that: ZVOL under DRBD at 109,000 write IOPS used 17.6 of the node's 36 threads on average, half the CPU, while QCOW2 under DRBD at 157,000 IOPS used 4.9 threads. Both figures include fio itself. This matters for nodes that run virtual machines: CPU taken by storage isn't available to the guests.

Memory is the other way around. QCOW2 starts its own qemu-storage-daemon process for every attached volume. It takes 48 MB on a 30 GB volume and 84 MB on a 100 GB volume without snapshots, plus 15–20 MB for every layer in the snapshot chain, which is the cache of their metadata. With a hundred volumes attached to a node, these processes take 5–8 GB of memory that virtual machines won't get. ZFS uses memory differently: it has one shared ARC cache for the whole node, which grows up to a set limit. In our tests, that limit was 16 GB.

## Question one: can SAN do without QCOW2

First, why one pool for the whole node doesn't work. An LVM thin pool and a ZFS pool both keep their own metadata, and only one host can work with it at a time. If you put the volumes of all virtual machines into one pool, you can't move a single VM to another node: you'd have to move the whole pool along with all the other volumes. So on a shared LUN, each volume would need its own pool in its own LV.

In terms of speed, a thin pool per volume beats QCOW2, as Figure 2 shows. A ZFS pool per volume is the worst on writes, CPU, and latency. On top of that, every time a volume moves to another node, you have to export the pool on the old node and import it on the new one (zpool export and zpool import), and every imported pool starts its own kernel threads.

The choice, however, comes down not to speed but to how snapshots work in each option. A snapshot of a thin pool volume, and any clone made from it, are also thin volumes in the same pool, sharing metadata and data blocks. The pool is active on only one node at a time, so a clone can only run where the original volume runs. To run a clone on another node, you have to copy it in full. ZFS is the same: the only way to take a clone out of its pool is zfs send, which again means copying.

Snapshots in QCOW2 work differently. When you take a snapshot, the current image layer becomes read-only and stays as a separate LV that all nodes can read at the same time. A clone in QCOW2 is a new layer that receives only the changes, while QEMU reads everything else from the layer underneath. Such a clone runs on any node and moves between nodes independently of the original volume and of other clones. So you can start as many virtual machines as you like from one golden image on different nodes, without copying anything.

A separate thin pool for every volume also makes the cluster harder to operate:

- you can only snapshot a thin pool on the node where it's active, that is, where the virtual machine runs, while in our design only one node, the coordinator, changes the shared VG metadata, so that two nodes never edit it at once;
- if a node fails, you have to run thin_check on the pool before the volume can start on another node;
- every volume turns into three LVs in the shared VG: data, metadata, and a spare volume for metadata recovery.

So for SAN, we decided that QCOW2 on a plain LV is worth it. The decision has two downsides: every request passes through a userspace process, which adds about 75 µs, and every attached volume needs its own qemu-storage-daemon process with its own memory. We can live with that. On a real array, a request already takes hundreds of microseconds, so the overhead is 15–35%, not the several-fold slowdown seen on the ramdisk. QCOW2 uses as much CPU as LVM. Memory for the processes is predictable, so you can budget for it when sizing nodes. In return, QCOW2 gives us what this was all about: snapshots and clones that work on any node and support live migration on any array.

## How snapshots slow down writes

On the ramdisk, snapshots barely slowed anything down, but we don't trust that result. After a snapshot, the first 4 KB write to any block forces the stack to copy the whole block: a 64 KB chunk for LVM-thin and a 64 KB cluster for QCOW2. This is copy-on-write: the old data has to stay in the snapshot, so the new data goes into a copy. In RAM, copying 64 KB takes a couple of microseconds, so on a ramdisk it's almost invisible. Besides, the test writes across the whole volume, and on a ramdisk all blocks get copied within the first few seconds, after which there's nothing left to copy. That's why we measured the effect of snapshots on HDD and NVMe.

We ran these tests with the second question already in mind, so all volumes in them ran under DRBD. DRBD is the same for all three stacks, so it doesn't affect how they compare with each other.

### HDD

![Effect of snapshots on HDD](image3.png "Figure 5. IOPS on HDD with no snapshots, one snapshot, and two snapshots; the number of snapshots is shown under the bars.")

|  | LVM-thin | QCOW2 + VDUSE | ZVOL |
|---|---|---|---|
| Write 4K, QD128 | 907 → 188 → 187 | 901 → 418 → 391 | 360 → 360 → 362 |
| Write 4K, 4 × QD128 | 1125 → 204 → 196 | 1117 → 417 → 397 | 291 → 305 → 313 |
| Write 4K, QD1 + fsync | 146 → 31 → 29 | 138 → 31 → 28 | 31 → 57 → 63 |
| Read 4K, QD1 | 165 → 161 → 158 | 149 → 149 → 146 | 93 → 88 → 97 |
| Read 4K, QD128 | 618 → 615 → 612 | 619 → 616 → 589 | 438 → 420 → 431 |

Without snapshots, LVM-thin and QCOW2 are both limited by the disk itself and score the same, about 900 random write IOPS. After the first snapshot, random writes on LVM-thin drop fivefold to 188 IOPS, and on QCOW2 they halve to 418 IOPS. Writes with fsync drop equally on both, from about 140 to 31 IOPS. A second snapshot adds almost nothing on top.

31 synchronous writes per second is about 32 ms per write. A database on such a volume can commit about 30 transactions per second in a single thread after a snapshot, instead of 140. A 100 GB volume on HDD doesn't get fully copied within the one-minute test, so the slowdown lasts until the test ends. If you snapshot HDD volumes on a schedule, for example for backups, expect writes on the volume to be much slower after each snapshot until the blocks being written to have been copied.

ZVOL on HDD is slower from the start, at 360 random write IOPS. The block size is the likely cause. ZVOL stores data in 16 KB blocks, so to write 4 KB it first has to read the whole block, and on an HDD every extra read means an extra head movement. Snapshots, on the other hand, barely affect ZVOL's speed: ZFS always writes new data to a new location rather than over the old data, so it has nothing to copy on write. ZVOL's writes with fsync even went up after snapshots, from 31 to 63 IOPS; we didn't investigate why.

### NVMe

![The first minute after a snapshot on NVMe](image8.png "Figure 6. IOPS during the first minute after a snapshot on NVMe. While blocks are being copied, LVM-thin and QCOW2 slow down, and once all of the volume's blocks are copied, both return to their usual speed.")

On NVMe, the average IOPS over a minute gives a misleading picture. Here the volume's blocks get copied in 15–30 seconds, after which the snapshot no longer slows writes down, and a one-minute average mixes the slow part of the test with the fast one. That's why on NVMe we recorded IOPS for every second (Figure 6).

|  | LVM-thin | QCOW2 + VDUSE | ZVOL |
|---|---|---|---|
| Write 4K, QD1 + fsync | 8.7K → 1.5K | 3.4K → 1.3K | 2.4K → 2.6K |
| Write 4 × QD128, first 15 s | 13K | 23K | 40K |
| Write 4 × QD128, after second 30 | 78K | 109K | 37K |
| Write 4 × QD128, no snapshot | 81K | 111K | 41K |
| CPU per write 4 × QD128, without → with snapshot | 37 → 52 µs | 41 → 54 µs | 228 → 192 µs |

While blocks are being copied, QCOW2 delivers 23,000 IOPS and LVM-thin 13,000, so QCOW2 is 1.5–2 times faster here. ZVOL copies nothing and stays at the same 40,000. Once copying is done, LVM-thin and QCOW2 return to 78,000 and 109,000, while ZVOL stays at 37,000. Writes with fsync after a snapshot drop to 1,300–1,500 IOPS on LVM-thin and QCOW2, and don't change on ZVOL.

Right after a snapshot, a virtual machine that writes heavily slows down about sixfold on LVM-thin (from 81,000 to 13,000 IOPS) and about fivefold on QCOW2 (from 111,000 to 23,000). The speed comes back within 15–30 seconds. On ZVOL a snapshot goes unnoticed, but even without snapshots ZVOL writes two to three times slower. LVM-thin and QCOW2 also spend more CPU per write after a snapshot: 52 and 54 µs instead of 37 and 41.

### What we accounted for in the methodology

- A ramdisk hides the slowdown from snapshots. Copying a block in memory costs almost nothing, and all of the volume's blocks get copied within a few seconds.
- ZFS doesn't write zeros. In our first run, we filled the ZVOL with zeros, and ZFS, with compression on by default, didn't write them to disk: out of 100 GB, only 27 ended up on disk. As a result, ZVOL on HDD showed 24,600 random write IOPS, which this disk physically can't do. Fill volumes with incompressible data before testing.
- A one-minute average hides the dip. On a fast disk, a snapshot slows writes down only for the first few seconds, so you need to record IOPS every second.
- A thin pool is easy to overfill. If a volume has two snapshots and the whole volume has been overwritten, the pool needs room for three full copies of the volume. Once, we got the math wrong, the pool filled up, and DRBD detached the disk. On production systems, you need to watch how full the thin pool is, or the volume will stop.

## Question two: does local storage need QCOW2

Local disks don't need a shared LUN: each node works with its own disks, and DRBD, which can sit on top of any stack, replicates volumes between nodes. Here each node gets one thin pool or ZFS pool rather than one per volume, so the problems from the previous section don't apply. QCOW2 can go either below or above DRBD (Figure 7), and we measured both options.

![Stacks in local mode](image5.png "Figure 7. Stacks in local mode: DRBD sits on top in all of them, and QCOW2 can go either below or above DRBD.")

![Stack performance in local mode](image7.png "Figure 8. Stack performance in local mode. Results for QCOW2 below and above DRBD differ by no more than 15%.")

With DRBD, the stacks rank the same way as without it, but all the numbers are lower, because DRBD does its own work on every write. QCOW2 below and above DRBD differ by at most ±15%. The "above" option is more reliable: DRBD sits directly on the LV, so if the qemu-storage-daemon process crashes, DRBD doesn't lose its disk.

The "above" option has two more advantages. The image layers live on a DRBD device that can be opened on any node, so the virtual machine supports live migration. Also, the layer chain can span different storage: for example, the base image can live on a shared LUN while the layer the VM writes to sits on a local disk. In the "below" option, the image is available only on its own node, and both of these capabilities are lost.

![Stack performance on NVMe without snapshots](image6.png "Figure 9. Stack performance on NVMe without snapshots. ZVOL reads exceed 100% because part of the data is served from the ARC cache in memory.")

On NVMe without snapshots, LVM-thin beats QCOW2 on writes with fsync (65% of the bare device versus 25% for QCOW2) and on single-queue reads (89% versus 49%). QCOW2 is faster on parallel writes. ZVOL falls behind on writes but reads best of all, thanks to the ARC cache.

Compared with LVM-thin, QCOW2 has no scenario where it clearly wins. It slows down less after a snapshot, but without snapshots LVM-thin is faster on synchronous writes and single reads, and those are what databases feel most. QCOW2's main advantage, clones available from every node, doesn't apply to local disks, because the layer lives on one node's disk.

Compared with ZFS, our main local backend, the picture is different.

| NVMe, stack under DRBD | QCOW2 + DRBD | ZVOL + DRBD |
|---|---|---|
| write 4K, QD1 + fsync | 3.4K | 2.4K |
| write 4K, QD128 | 77K | 50K |
| write 4K, 4 × QD128 | 111K | 41K |
| read 4K, QD1 | 5.2K | 9.5K |
| read 4K, QD128 | 99K | 184K |
| read 4K, 4 × QD128 | 149K | 320K |
| Write 4 × QD128, first 15 s after a snapshot | 23K | 40K |
| Write 4 × QD128, after second 30 | 109K | 37K |
| Write QD1 + fsync with a snapshot | 1.3K | 2.6K |
| CPU per write 4 × QD128 | 41 µs | 228 µs |
| p99 write latency, QD128 (ramdisk, no DRBD) | 3.7 ms | 148 ms |
| Memory | a qemu-storage-daemon per volume | shared ARC, 16 GB in our setup |

QCOW2 writes 1.5–2.7 times faster than ZVOL, uses five times less CPU per write, and never has 150 ms latency spikes. It's worse on reads, on synchronous writes after a snapshot, and in the first seconds after a snapshot.

A separate qemu-storage-daemon process per volume adds no new work for us here: the logic that starts these processes and watches over them will exist for SAN anyway. If a node runs many virtual machines that write heavily, QCOW2 will free up CPU and remove the 150 ms stalls. If the workload mostly reads and the data fits in cache, ZFS will be faster.

We haven't reached a final conclusion on this question yet, for several reasons. We did one run. The NVMe baseline was a file on xfs behind a loop device, not the bare disk. The 20 GB volume almost entirely fit into the 16 GB ARC cache, which is why ZVOL read faster than the bare disk: the data came from memory. Finally, DRBD ran without a network. In a real deployment, DRBD sends every write to another node and waits for confirmation, so the network will cap write speed for every stack, and the write gap between them may shrink.

Speed isn't the only consideration. ZFS isn't part of the mainline Linux kernel: its module is built separately for each kernel version and updated along with the kernel. On the other hand, ZFS offers what neither LVM-thin nor QCOW2 has: checksums for data and metadata, verification of the whole pool (scrub), compression, and sending snapshots to another machine (send/recv). Checksums let you detect that a disk returned corrupted data instead of passing it to the application without any error. QCOW2 gets by with what's already in the mainline kernel, device mapper and VDUSE, but like LVM-thin it doesn't verify data integrity.

I also have a personal distrust of LVM-thin: I've lost data on it several times, and that has never happened to me on ZFS.

## Conclusions and what to choose

|  | LVM-thin | QCOW2 + VDUSE | ZVOL |
|---|---|---|---|
| Write QD1 + fsync, no snapshot | best (65%) | 25% | 18% |
| Parallel write, no snapshot | 78% | best (106%) | 39% |
| Read QD1 | 89% | 49%, every request goes through userspace | 90% |
| Parallel read | 65% | 52% | 113%, part of the data from the ARC cache |
| First seconds after a snapshot | worst | 1.5–2 times better than LVM-thin | no slowdown |
| CPU per write (4 × QD128) | 37 µs | 41 µs | 228 µs |
| Memory | almost none | 48–120 MB per volume (qemu-storage-daemon process) | ARC, 16 GB in our setup |
| Clones and snapshots on a shared LUN | only on the pool's node | on any node | only on the pool's node |
| Data integrity checks | none | none | checksums, scrub |
| Kernel requirements | device mapper, in the mainline kernel | VDUSE, in the mainline kernel, plus a userspace daemon | out-of-tree ZFS module |

Percentages are relative to the bare device, on NVMe, with the stack under DRBD. The NVMe baseline here is a loop device on a file on xfs, and on writes it's weaker than the stacks themselves. That's why QCOW2's parallel writes come out above 100%.

For SAN, we decided to use QCOW2 on a plain LV, as planned. A thin pool per volume is faster, but its snapshots and clones are tied to the node where the pool is active, and a ZFS pool per volume is slower on top of that. QCOW2 adds about 75 µs to every request and tens of megabytes of memory for every attached volume. In return, it gives you snapshots and clones that work on any node, live migration, and support for any array without a vendor driver. If you have a Fibre Channel or iSCSI array and want the same things in Kubernetes that you had in VMware, this is the option we're building in Blockstor. When planning such a deployment, keep three things in mind:

- with a hundred volumes per node, the qemu-storage-daemon processes will take 5–8 GB of memory;
- by our estimate, single requests will be 15–35% slower than on the raw device, while parallel load will feel it less;
- after a snapshot, writes to the volume slow down until the blocks have been copied, and this is much more noticeable on HDD than on NVMe, so it's better to take backup snapshots during off-peak hours.

For local disks, the question is still open, but our numbers already show which stack suits which job.

- LVM-thin suits databases and other workloads with synchronous writes and single reads best: it has the best results on writes with fsync and single-queue reads, and it uses almost no memory. Its downsides are a sharp slowdown after a snapshot, the risk of overfilling the pool, and no checksums.
- ZFS remains our main choice where data safety matters and reads dominate. It verifies checksums and supports scrub, compression, and snapshot sending, its snapshots cause no slowdown, and its parallel reads are the best thanks to the cache. The price is CPU on writes (five to six times more than the others), rare latency spikes of up to 150 ms, and memory for the ARC.
- QCOW2 under DRBD writes faster than ZFS and uses less CPU, but reads slower, and it doesn't clearly beat LVM-thin at anything. It may be useful where there's a lot of parallel writing and too little CPU, or where you need a layer chain that spans different storage. Once we finish shared LUN support, we'll look separately at QCOW2 for local storage on top of replicated DRBD.

We're now testing the QCOW2 backend for shared LUNs on our test bench. We'll write about it separately once it's ready for release.

You can follow the development of these features in the pull requests below, and we'd love your help with reviews and testing:

- [thick volumes on shared LVM](https://github.com/cozystack/blockstor/pull/375);
- [QCOW2 on shared LVM](https://github.com/cozystack/blockstor/pull/376);
- [QCOW2 snapshots, restore, and clones](https://github.com/cozystack/blockstor/pull/380);
- [linstor-csi patch: RWX volumes on shared thin pools](https://github.com/cozystack/blockstor-csi/pull/3).

### P. S.

- [LVM + QCOW2: creating a perfect CSI driver for shared SAN in Kubernetes](https://blog.deckhouse.io/lvm-qcow2-creating-a-perfect-csi-driver-for-shared-san-in-kubernetes-81455201590e)
- [Comparing LINSTOR, Ceph, Mayastor, & Vitastor Storage Performance in Kubernetes](https://linbit.com/blog/comparing-linstor-ceph-mayastor-vitastor-storage-performance-in-kubernetes/)
- [Blockstor: LINSTOR-compatible storage for Kubernetes](https://cozystack.io/blog/2026/08/blockstor-linstor-compatible-storage-for-kubernetes/)
- [Blockstor on GitHub](https://github.com/cozystack/blockstor)
- [Raw benchmark results](https://gist.github.com/kvaps/48fe89bb2ac27c7258d9482ae5591192)
