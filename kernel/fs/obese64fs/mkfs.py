import os
import struct
import sys
import time

MAGIC = b"OBESE_64"
EOC = 0xFFFFFFFFFFFFFFFF
FREE = 0x0000000000000000

FLAG_FILE = 1 << 0
FLAG_DIR = 1 << 1
FLAG_USED = 1 << 2

DIR_ENTRY_SIZE = 128
BLOCK_SIZE = 512
SECTORS_PER_CLUSTER = 8
CLUSTER_SIZE = BLOCK_SIZE * SECTORS_PER_CLUSTER  # 4096 bytes
DISK_BYTES = 32 * 1024 * 1024  # 32 MiB

# Homogeneous layout (in 512-byte blocks):
# Block 0: Superblock (stores root_start_cluster = 2)
# Blocks 1..128: 64-bit FAT table (8-byte little-endian uint64 per cluster)
# Blocks 129+: Data clusters starting at Cluster 2 (Cluster 2 = Block 129)
FAT_START_BLOCK = 1
FAT_BLOCKS = 128
DATA_START_BLOCK = FAT_START_BLOCK + FAT_BLOCKS  # 129
ROOT_START_CLUSTER = 2


def cluster_offset(data_offset: int, cluster: int) -> int:
    return data_offset + (cluster - ROOT_START_CLUSTER) * CLUSTER_SIZE


def write_fat_entry(img: bytearray, fat_offset: int, cluster: int, value: int) -> None:
    struct.pack_into("<Q", img, fat_offset + cluster * 8, value)


def pack_dir_entry(name: str, size: int, start_cluster: int, flags: int, mtime: int) -> bytes:
    name_bytes = name.encode("utf-8", errors="replace")[:63].ljust(64, b"\x00")
    reserved = b"\x00" * 32
    return struct.pack("<64sQQQQ32s", name_bytes, size, start_cluster, mtime, flags, reserved)


def alloc_chain(
    img: bytearray,
    fat_offset: int,
    data_offset: int,
    next_free_cluster: list[int],
    total_clusters: int,
    num_clusters: int,
) -> int:
    if num_clusters < 1:
        raise ValueError("Cluster chain must allocate at least 1 cluster")
    start = next_free_cluster[0]
    if start + num_clusters > total_clusters:
        raise ValueError("Disk image out of cluster space")

    for i in range(num_clusters):
        cur = start + i
        nxt = (start + i + 1) if (i + 1 < num_clusters) else EOC
        write_fat_entry(img, fat_offset, cur, nxt)
        pos = cluster_offset(data_offset, cur)
        img[pos : pos + CLUSTER_SIZE] = b"\x00" * CLUSTER_SIZE

    next_free_cluster[0] += num_clusters
    return start


def append_dir_entry(
    img: bytearray,
    fat_offset: int,
    data_offset: int,
    dir_start_cluster: int,
    entry_bytes: bytes,
) -> None:
    # Walk the directory's FAT chain to find the first unused slot
    cur = dir_start_cluster
    while True:
        pos = cluster_offset(data_offset, cur)
        for slot in range(CLUSTER_SIZE // DIR_ENTRY_SIZE):
            off = pos + slot * DIR_ENTRY_SIZE
            # Flags are at offset 64 + 8 + 8 + 8 = 88 (uint64)
            flags = struct.unpack_from("<Q", img, off + 88)[0]
            if (flags & FLAG_USED) == 0:
                img[off : off + DIR_ENTRY_SIZE] = entry_bytes
                return

        nxt = struct.unpack_from("<Q", img, fat_offset + cur * 8)[0]
        if nxt == EOC or nxt == FREE:
            raise ValueError("Directory cluster chain full in packer script")
        cur = nxt


def build_image(src_path: str, out_img: str) -> None:
    if not os.path.exists(src_path):
        raise FileNotFoundError(f"Path not found: {src_path}")

    if os.path.isfile(src_path):
        files = [(os.path.basename(src_path), src_path)]
    else:
        files = [
            (entry.name, entry.path)
            for entry in os.scandir(src_path)
            if entry.is_file()
        ]

    total_blocks = DISK_BYTES // BLOCK_SIZE
    data_blocks = total_blocks - DATA_START_BLOCK
    total_clusters = ROOT_START_CLUSTER + (data_blocks // SECTORS_PER_CLUSTER)

    img = bytearray(DISK_BYTES)
    fat_offset = FAT_START_BLOCK * BLOCK_SIZE
    data_offset = DATA_START_BLOCK * BLOCK_SIZE
    now = int(time.time())

    # Reserve FAT entries 0 and 1 (standard convention)
    write_fat_entry(img, fat_offset, 0, EOC)
    write_fat_entry(img, fat_offset, 1, EOC)

    next_free_cluster = [ROOT_START_CLUSTER]

    # 1. Allocate cluster 2 as the root directory (just like any other directory)
    root_cluster = alloc_chain(img, fat_offset, data_offset, next_free_cluster, total_clusters, 1)
    assert root_cluster == ROOT_START_CLUSTER

    # 2. Superblock at Block 0
    superblock = struct.pack(
        "<8sQQQQQQQ",
        MAGIC,
        BLOCK_SIZE,
        CLUSTER_SIZE,
        FAT_START_BLOCK,
        DATA_START_BLOCK,
        root_cluster,
        total_clusters,
        0,  # version / flags
    )
    img[0 : len(superblock)] = superblock

    # 3. Create an empty "/dev" directory in root using the exact same cluster/FAT mechanism
    dev_cluster = alloc_chain(img, fat_offset, data_offset, next_free_cluster, total_clusters, 1)
    dev_entry = pack_dir_entry(
        name="dev",
        size=0,
        start_cluster=dev_cluster,
        flags=FLAG_DIR | FLAG_USED,
        mtime=now,
    )
    append_dir_entry(img, fat_offset, data_offset, root_cluster, dev_entry)

    # 4. Pack files into root with identical FAT chain allocation
    for name, file_path in files:
        with open(file_path, "rb") as f:
            data = f.read()

        clusters_needed = max(1, (len(data) + CLUSTER_SIZE - 1) // CLUSTER_SIZE)
        start_cluster = alloc_chain(
            img, fat_offset, data_offset, next_free_cluster, total_clusters, clusters_needed
        )

        for c in range(clusters_needed):
            chunk = data[c * CLUSTER_SIZE : (c + 1) * CLUSTER_SIZE]
            pos = cluster_offset(data_offset, start_cluster + c)
            img[pos : pos + len(chunk)] = chunk

        file_entry = pack_dir_entry(
            name=name,
            size=len(data),
            start_cluster=start_cluster,
            flags=FLAG_FILE | FLAG_USED,
            mtime=now,
        )
        append_dir_entry(img, fat_offset, data_offset, root_cluster, file_entry)

    with open(out_img, "wb") as f:
        f.write(img)

    print(
        f"Created {out_img} ({DISK_BYTES} bytes): root@cluster {root_cluster}, "
        f"/dev@cluster {dev_cluster}, {len(files)} file(s)."
    )


if __name__ == "__main__":
    if len(sys.argv) != 3:
        print("Usage: python mkobese64.py <file_or_dir> <output.img>")
        sys.exit(1)
    build_image(sys.argv[1], sys.argv[2])