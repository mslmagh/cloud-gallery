"""S3-triggered Lambda: turns an uploaded image into a thumbnail and marks the
photo as ready in DynamoDB."""

import io
import os
import urllib.parse

from PIL import Image, ImageOps

MAX_BYTES = 8 * 1024 * 1024
THUMB_SIZE = int(os.environ.get("THUMB_SIZE", "480"))

_clients = {}


def clients():
    # Created on first use so the module can be imported in tests without AWS
    # credentials or a region; reused across warm invocations.
    if not _clients:
        import boto3

        _clients["s3"] = boto3.client("s3")
        _clients["table"] = boto3.resource("dynamodb").Table(os.environ["TABLE_NAME"])
    return _clients["s3"], _clients["table"]


def parse_key(key):
    """uploads/{ownerId}/{photoId} -> (ownerId, photoId), or None for anything else."""
    parts = key.split("/")
    if len(parts) != 3 or parts[0] != "uploads" or not parts[1] or not parts[2]:
        return None
    return parts[1], parts[2]


def make_thumbnail(data, size=THUMB_SIZE):
    """Returns (jpeg_bytes, original_width, original_height)."""
    image = Image.open(io.BytesIO(data))
    # Phone photos store rotation in EXIF; without this the thumbnail is sideways.
    image = ImageOps.exif_transpose(image)
    width, height = image.size
    image.thumbnail((size, size))
    out = io.BytesIO()
    image.convert("RGB").save(out, format="JPEG", quality=85)
    return out.getvalue(), width, height


def set_status(table, owner_id, photo_id, status, extra=None):
    names = {"#s": "status"}
    values = {":s": status}
    expression = "SET #s = :s"
    for name, value in (extra or {}).items():
        names[f"#{name}"] = name
        values[f":{name}"] = value
        expression += f", #{name} = :{name}"
    table.update_item(
        Key={"ownerId": owner_id, "photoId": photo_id},
        UpdateExpression=expression,
        ExpressionAttributeNames=names,
        ExpressionAttributeValues=values,
        # An object without a database record did not come from the API.
        ConditionExpression="attribute_exists(photoId)",
    )


def process(bucket, key, size_bytes):
    parsed = parse_key(key)
    if parsed is None:
        print(f"skipping unexpected key {key}")
        return
    owner_id, photo_id = parsed
    s3, table = clients()

    try:
        if size_bytes > MAX_BYTES:
            raise ValueError(f"object is {size_bytes} bytes, limit is {MAX_BYTES}")
        data = s3.get_object(Bucket=bucket, Key=key)["Body"].read()
        thumbnail, width, height = make_thumbnail(data)
        thumb_key = f"thumbs/{owner_id}/{photo_id}.jpg"
        s3.put_object(Bucket=bucket, Key=thumb_key, Body=thumbnail, ContentType="image/jpeg")
    except Exception as error:  # noqa: BLE001 - any failure must reach the user as a status
        print(f"failed to process {key}: {error}")
        set_status(table, owner_id, photo_id, "failed")
        return

    set_status(
        table,
        owner_id,
        photo_id,
        "ready",
        {"thumbKey": thumb_key, "width": width, "height": height, "sizeBytes": size_bytes},
    )
    print(f"processed {key} -> {thumb_key} ({width}x{height})")


def handler(event, context):
    for record in event.get("Records", []):
        bucket = record["s3"]["bucket"]["name"]
        # S3 URL-encodes keys in event payloads.
        key = urllib.parse.unquote_plus(record["s3"]["object"]["key"])
        process(bucket, key, record["s3"]["object"].get("size", 0))
