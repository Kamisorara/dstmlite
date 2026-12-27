"""Declare the .dstpack document type in an app bundle's Info.plist.

The in-game document picker matches files against declared UTIs. Registering
an imported UTI for the ``dstpack`` extension makes the picker reliably list
pack files on device, the same way the DSTM base package declares its type.
"""

from __future__ import annotations

import os
import plistlib
from pathlib import Path

PACK_UTI = "com.dstmlite.dstpack"
PACK_EXTENSION = "dstpack"


class DeclareError(Exception):
    """Base error for Info.plist declarations."""


class InfoPlistError(DeclareError):
    """The app bundle has no readable Info.plist."""


def _declaration() -> dict:
    return {
        "UTTypeIdentifier": PACK_UTI,
        "UTTypeDescription": "DST Media Pack",
        "UTTypeConformsTo": ["public.data", "public.zip-archive"],
        "UTTypeTagSpecification": {
            "public.filename-extension": [PACK_EXTENSION],
        },
    }


def _document_type() -> dict:
    return {
        "CFBundleTypeName": "DST Media Pack",
        "LSItemContentTypes": [PACK_UTI],
        "LSHandlerRank": "Alternate",
    }


def declare_dstpack(app_dir: str | os.PathLike[str]) -> dict:
    """Add the dstpack UTI to ``app_dir/Info.plist``; idempotent."""

    root = Path(app_dir)
    plist_path = root / "Info.plist"
    if not plist_path.is_file():
        raise InfoPlistError(f"{plist_path} not found")

    with plist_path.open("rb") as fh:
        plist = plistlib.load(fh)

    declarations = list(plist.get("UTImportedTypeDeclarations", []))
    uti_added = not any(
        item.get("UTTypeIdentifier") == PACK_UTI for item in declarations
    )
    if uti_added:
        declarations.append(_declaration())
        plist["UTImportedTypeDeclarations"] = declarations

    doc_types = list(plist.get("CFBundleDocumentTypes", []))
    doc_added = not any(
        PACK_UTI in (item.get("LSItemContentTypes") or []) for item in doc_types
    )
    if doc_added:
        doc_types.append(_document_type())
        plist["CFBundleDocumentTypes"] = doc_types

    # Expose the app's Documents in Files/Finder so packs can be copied into
    # the inbox folder without a share extension.
    sharing_added = plist.get("UIFileSharingEnabled") is not True
    if sharing_added:
        plist["UIFileSharingEnabled"] = True
    opening_added = plist.get("LSSupportsOpeningDocumentsInPlace") is not True
    if opening_added:
        plist["LSSupportsOpeningDocumentsInPlace"] = True

    if uti_added or doc_added or sharing_added or opening_added:
        with plist_path.open("wb") as fh:
            plistlib.dump(plist, fh, fmt=plistlib.FMT_XML)

    return {
        "app_dir": str(root),
        "uti": PACK_UTI,
        "uti_added": uti_added,
        "document_type_added": doc_added,
        "file_sharing_added": sharing_added,
        "open_in_place_added": opening_added,
    }
