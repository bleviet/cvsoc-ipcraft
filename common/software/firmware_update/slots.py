"""Two slots with a version each. One runs, the other one takes the next update.

    <root>/slot_a/, slot_b/   the files of a version with its signed manifest
    <root>/state.json         which slot is valid, which one is being tried, what happened
    <root>/active             link to the slot in use, for start scripts

An update counts only when `active_slot` in state.json is changed, after the new version has
shown that it works. Until then a power cut or a failure at any point leads back to the old
version, whose files are not touched.
"""

import hashlib
import json
import logging
import os
import shutil
import threading
import time
from dataclasses import dataclass, field

from .bundle import BundleError, check_folder, read_package, version_number

SLOTS = ("slot_a", "slot_b")
HISTORY = 20
log = logging.getLogger(__name__)


@dataclass
class Health:
    """What a check of the running version found. `works` names what it can do: an update
    must not lose anything of that. `details` goes into the answer to the client."""
    ok: bool
    message: str
    works: frozenset = frozenset()
    details: dict = field(default_factory=dict)


class Product:
    """What is updated: a phase makes a class from this. `stop`, `load_fpga` and `start`
    return (worked, message). An exception counts as a failure."""

    name = ""                  # as in the packages
    files = ()                 # what every package must have; it may have more
    executables = ()

    def stop(self) -> tuple:
        """End the program. True only if it is gone: loading an FPGA design while a program
        still uses the bridge stops the bus of the ARM cores for good."""
        raise NotImplementedError

    def load_fpga(self, folder: str) -> tuple:
        raise NotImplementedError

    def start(self, folder: str) -> tuple:
        raise NotImplementedError

    def check_health(self) -> Health:
        raise NotImplementedError


def sync_folder(path: str) -> None:
    fd = os.open(path, os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def write_file(path: str, data: bytes, mode: int = 0o644) -> None:
    """The file is complete on the SD card, or it is as before."""
    new = f"{path}.new"
    with open(os.open(new, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, mode), "wb") as f:
        f.write(data)
        f.flush()
        os.fchmod(f.fileno(), mode)
        os.fsync(f.fileno())
    os.replace(new, path)
    sync_folder(os.path.dirname(path))


class SlotManager:
    def __init__(self, root: str, product: Product, key, allow_downgrade: bool = False):
        self.root = os.path.abspath(root)
        self.product, self.key, self.allow_downgrade = product, key, allow_downgrade
        self.state_path = os.path.join(self.root, "state.json")
        self.active_link = os.path.join(self.root, "active")
        self.lock = threading.Lock()           # one update at a time
        self.step = ""                         # what an update is doing, for status()
        self.last_result = None                # how the last one ended, for who did not wait:
        self.finished = 0                      # its number says whether it is a new one
        for slot in SLOTS:
            os.makedirs(self.folder(slot), exist_ok=True)
        self.state = self._load_state()
        self._point_link_to(self.state["active_slot"])

    # ── State ────────────────────────────────────────────────────────────────
    def folder(self, slot: str) -> str:
        return os.path.join(self.root, slot)

    def _load_state(self) -> dict:
        state = {}
        try:
            with open(self.state_path, encoding="utf-8") as f:
                state = json.load(f)
        except FileNotFoundError:
            pass
        except (OSError, ValueError) as exc:
            log.warning("state.json is damaged (%s): using the slot of the link", exc)
        if not isinstance(state, dict) or state.get("active_slot") not in SLOTS:
            try:
                linked = os.readlink(self.active_link)
            except OSError:
                linked = ""
            state = {"active_slot": linked if linked in SLOTS else SLOTS[0]}
        return {"pending_slot": None, "boot_count": 0, "last_rollback": None, "history": [], **state}

    def _save(self, **changes) -> None:
        self.state.update(changes)
        self.state["history"] = self.state["history"][-HISTORY:]
        write_file(self.state_path, (json.dumps(self.state, indent=2) + "\n").encode())

    def _point_link_to(self, slot: str) -> None:
        new = f"{self.active_link}.new"
        if os.path.lexists(new):
            os.unlink(new)
        os.symlink(slot, new)
        os.replace(new, self.active_link)
        sync_folder(self.root)

    @staticmethod
    def other(slot: str) -> str:
        return SLOTS[1 - SLOTS.index(slot)]

    def manifest(self, slot: str) -> dict:
        """For display; use check_folder() to rely on it."""
        try:
            with open(os.path.join(self.folder(slot), "manifest.json"), encoding="utf-8") as f:
                manifest = json.load(f)
            return manifest if isinstance(manifest, dict) else {}
        except (OSError, ValueError):
            return {}

    def status(self) -> dict:
        active = self.state["active_slot"]
        manifest, standby = self.manifest(active), self.manifest(self.other(active))
        return {
            "product": self.product.name,
            "active_slot": active,
            "active_version": manifest.get("version", "unknown"),
            "active_description": manifest.get("description", ""),
            "standby_slot": self.other(active),
            "standby_version": standby.get("version"),
            "busy": self.lock.locked(),
            "step": self.step,
            "last_result": self.last_result,
            **{k: self.state[k] for k in ("pending_slot", "boot_count", "last_rollback")},
            "history": self.state["history"][-5:],
        }

    def _record_rollback(self, failed: str, restored: str, stage: str, reason: str, **more) -> None:
        entry = dict(timestamp=int(time.time()), failed_slot=failed, restored_slot=restored,
                     stage=stage, reason=reason, **more)
        self.state["history"].append(entry)
        self._save(active_slot=restored, pending_slot=None, last_rollback=entry)

    # ── Start of the board ───────────────────────────────────────────────────
    def recover(self) -> dict:
        """Choose the slot to start with: back to the valid one if the power failed during an
        update, and to the other one if files are damaged."""
        active, pending = self.state["active_slot"], self.state["pending_slot"]
        self.state["boot_count"] += 1
        reason = ""
        if pending:
            reason = f"the board restarted while it tried {pending}"
            self._record_rollback(pending, active, "boot_guard", reason)
        try:
            check_folder(self.folder(active), self.key, self.product)
        except BundleError as exc:
            reason = f"{active} is damaged: {exc}" if self.manifest(active) else f"{active} is empty"
            if not self.give_up(reason):
                reason += ", and there is no other version"
        self._save()
        self._point_link_to(self.state["active_slot"])
        return {"recovered": bool(reason), "active_slot": self.state["active_slot"], "reason": reason}

    def give_up(self, reason: str) -> bool:
        """The valid version does not start: take the other one from now on, if it is whole."""
        failed = self.state["active_slot"]
        other = self.other(failed)
        if not self._valid(other):
            return False
        self._record_rollback(failed, other, "boot_guard", reason)
        self._point_link_to(other)
        return True

    def boot(self) -> dict:
        """Load and start the valid version, or the other one if that fails."""
        with self.lock:
            try:
                return self._boot()
            finally:
                self.step = ""

    def _boot(self) -> dict:
        recovery, steps = self.recover(), []
        first = self.state["active_slot"]
        if not self._valid(first):
            return dict(self._result("failed", steps), ok=False, reason=recovery["reason"])
        stopped, message = self._try(self.product.stop)     # what else may use the FPGA
        if not stopped:
            return dict(self._result("failed", steps), ok=False, reason=message)
        stage, reason, health = self._activate(first, steps)
        if stage and self._try(self.product.stop)[0] and self.give_up(f"it does not start: {reason}"):
            stage, reason, health = self._activate(self.state["active_slot"], steps)
        if stage:
            return dict(self._result("failed", steps), ok=False, reason=reason)
        return dict(self._result("started", steps), ok=True, **health.details)

    # ── Update ───────────────────────────────────────────────────────────────
    def apply(self, package: bytes, sha256: str = "") -> dict:
        """Install a package and start it. `status` of the result: "committed", "rejected"
        (nothing was changed), "rolled_back" (it did not work) or "busy". `sha256`: which
        package is meant, if somebody else could have replaced it."""
        if not self.lock.acquire(blocking=False):
            return dict(self._result("busy", []), ok=False, reason="another update is under way")
        try:
            result = self._apply(package, sha256)
            self.finished += 1
            self.last_result = dict(number=self.finished, **{k: result.get(k) for k in (
                "status", "failed_stage", "reason", "active_version")})
            return result
        finally:
            self.step = ""
            self.lock.release()

    def _apply(self, package: bytes, sha256: str) -> dict:
        steps = []
        active = self.state["active_slot"]
        standby = self.other(active)
        try:
            self._note(steps, "Checking signature and checksums")
            if sha256 and hashlib.sha256(package).hexdigest() != sha256:
                raise BundleError("package", "this is not the package that was meant")
            manifest, files = read_package(package, self.key, self.product)
            self._check_version(manifest["version"])
        except BundleError as exc:
            return self._rejected(steps, exc.stage, str(exc))
        version = manifest["version"]

        self._note(steps, f"Writing {version} to {standby}")
        try:
            self._fill(standby, files)
            check_folder(self.folder(standby), self.key, self.product)
        except (OSError, BundleError) as exc:
            return self._rejected(steps, "storage", str(exc))

        # What must still work afterwards; at the first installation nothing runs.
        before = self._health() if self._valid(active) else Health(False, "")
        self._save(pending_slot=standby)
        self._note(steps, "Stopping the running version")
        stopped, message = self._try(self.product.stop)
        if not stopped:
            self._save(pending_slot=None)
            return self._rejected(steps, "stop", f"the running version does not stop: {message}")

        stage, reason, health = self._activate(standby, steps, before.works)
        if stage:
            return self._roll_back(active, standby, stage, reason, steps)
        self.state["history"].append(dict(timestamp=int(time.time()), slot=standby,
                                          version=version, stage="committed", **health.details))
        self._save(active_slot=standby, pending_slot=None)
        self._note(steps, f"{version} is the valid version now")
        return dict(self._result("committed", steps), ok=True, previous_slot=active, **health.details)

    def _check_version(self, version: str) -> None:
        """A signed package stays valid for ever, so without this somebody could bring back an
        old version with a known weakness."""
        if self.allow_downgrade:
            return
        try:
            running = version_number(self.manifest(self.state["active_slot"]).get("version", ""))
        except BundleError:
            return                             # nothing installed yet
        if version_number(version) < running:
            raise BundleError("version", f"{version} is older than the running version "
                                         f"{'.'.join(map(str, running))}")

    def _fill(self, slot: str, files: dict) -> None:
        """Empty the slot and write the files, the manifest last: a slot that is only half
        written has none and is not valid."""
        folder = self.folder(slot)
        for name in sorted(os.listdir(folder), key=lambda n: not n.startswith("manifest")):
            path = os.path.join(folder, name)
            shutil.rmtree(path) if os.path.isdir(path) and not os.path.islink(path) else os.unlink(path)
        for name, data in files.items():
            write_file(os.path.join(folder, name), data,
                       0o755 if name in self.product.executables else 0o644)

    def _activate(self, slot: str, steps: list, must_work=frozenset()) -> tuple:
        """Load and start a slot. Returns (stage that failed or "", reason, health)."""
        folder = self.folder(slot)
        self._note(steps, f"Loading the FPGA design of {slot}")
        worked, message = self._try(self.product.load_fpga, folder)
        if not worked:
            return "fpga_programming", message, None
        self._point_link_to(slot)
        self._note(steps, f"Starting the program of {slot}")
        worked, message = self._try(self.product.start, folder)
        if not worked:
            return "app_start", message, None
        self._note(steps, "Checking whether it works")
        health = self._health()
        steps[-1] += f": {health.message}"
        if not health.ok:
            return "app_health_check", health.message, None
        lost = must_work - health.works
        if lost:
            return "app_health_check", f"it worked before, and does not now: {', '.join(sorted(lost))}", None
        return "", "", health

    def _roll_back(self, active: str, failed: str, stage: str, reason: str, steps: list) -> dict:
        self._note(steps, f"Failed ({reason}). Going back to {active}")
        failure, message = "stop", ""
        if not self._valid(active):
            message = "it has no version"
        else:
            stopped, message = self._try(self.product.stop)
            if stopped:
                failure, message, health = self._activate(active, steps)
        if failure:
            # At the next start of the board, boot() begins with the old version again.
            steps.append(f"{active} does not run either: {message}")
            self._point_link_to(active)
            health = None
        self._record_rollback(failed, active, stage, reason, recovery_healthy=bool(health))
        return dict(self._result("rolled_back", steps), ok=False, failed_stage=stage, reason=reason,
                    recovery_healthy=bool(health), **(health.details if health else {}))

    # ── Helpers ──────────────────────────────────────────────────────────────
    def _note(self, steps: list, text: str) -> None:
        self.step = text
        steps.append(text)
        log.info(text)

    @staticmethod
    def _try(action, *args) -> tuple:
        try:
            return action(*args)
        except Exception as exc:               # whatever it is, the way back must go on
            return False, f"{type(exc).__name__}: {exc}"

    def _valid(self, slot: str) -> bool:
        try:
            check_folder(self.folder(slot), self.key, self.product)
            return True
        except BundleError:
            return False

    def _health(self) -> Health:
        try:
            return self.product.check_health()
        except Exception as exc:
            return Health(False, f"{type(exc).__name__}: {exc}")

    def _result(self, status: str, steps: list) -> dict:
        active = self.state["active_slot"]
        return dict(status=status, steps=steps, active_slot=active,
                    active_version=self.manifest(active).get("version", "unknown"))

    def _rejected(self, steps: list, stage: str, reason: str) -> dict:
        return dict(self._result("rejected", steps), ok=False, failed_stage=stage, reason=reason)
