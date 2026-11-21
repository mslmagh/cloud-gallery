using System.Globalization;
using Amazon.DynamoDBv2;
using Amazon.DynamoDBv2.Model;
using Amazon.S3;
using Amazon.S3.Model;

namespace Api;

public record CreatePhotoRequest(string? Title, string? ContentType);

public record UploadTicket(string PhotoId, string UploadUrl);

public record PhotoDto(
    string PhotoId,
    string Title,
    string Status,
    string CreatedAt,
    string OriginalUrl,
    string? ThumbUrl,
    int? Width,
    int? Height);

/// <summary>All calls from Azure to AWS: photo records in DynamoDB, files in the private S3 bucket.</summary>
public sealed class PhotoStore(IAmazonS3 s3, IAmazonDynamoDB dynamo, IConfiguration configuration)
{
    public static readonly HashSet<string> AllowedContentTypes = ["image/jpeg", "image/png", "image/webp"];

    private static readonly TimeSpan UrlLifetime = TimeSpan.FromMinutes(10);

    private readonly string bucketName = configuration["Aws:BucketName"]
        ?? throw new InvalidOperationException("Missing configuration value 'Aws:BucketName'.");

    private readonly string tableName = configuration["Aws:TableName"]
        ?? throw new InvalidOperationException("Missing configuration value 'Aws:TableName'.");

    public async Task<UploadTicket> CreateAsync(string ownerId, string title, string contentType)
    {
        // Starts with a timestamp so the table's sort key orders photos by upload time.
        var photoId = $"{DateTime.UtcNow:yyyyMMddHHmmssfff}-{Guid.NewGuid().ToString("N")[..8]}";
        var originalKey = $"uploads/{ownerId}/{photoId}";

        await dynamo.PutItemAsync(new PutItemRequest
        {
            TableName = tableName,
            Item = new Dictionary<string, AttributeValue>
            {
                ["ownerId"] = new(ownerId),
                ["photoId"] = new(photoId),
                ["title"] = new(title),
                ["contentType"] = new(contentType),
                ["status"] = new("pending"),
                ["originalKey"] = new(originalKey),
                ["createdAt"] = new(DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture)),
            },
        });

        // The browser uploads straight to S3 with this URL; the file never
        // passes through the API, and the bucket stays private.
        var uploadUrl = await s3.GetPreSignedURLAsync(new GetPreSignedUrlRequest
        {
            BucketName = bucketName,
            Key = originalKey,
            Verb = HttpVerb.PUT,
            ContentType = contentType,
            Expires = DateTime.UtcNow.Add(UrlLifetime),
        });

        return new UploadTicket(photoId, uploadUrl);
    }

    public async Task<List<PhotoDto>> ListAsync(string ownerId)
    {
        var response = await dynamo.QueryAsync(new QueryRequest
        {
            TableName = tableName,
            KeyConditionExpression = "ownerId = :owner",
            ExpressionAttributeValues = new Dictionary<string, AttributeValue> { [":owner"] = new(ownerId) },
            ScanIndexForward = false,
            Limit = 60,
        });

        var result = new List<PhotoDto>();
        foreach (var item in response.Items ?? [])
        {
            var thumbKey = Text(item, "thumbKey");
            result.Add(new PhotoDto(
                item["photoId"].S,
                Text(item, "title") ?? "",
                Text(item, "status") ?? "pending",
                Text(item, "createdAt") ?? "",
                await ReadUrlAsync(item["originalKey"].S),
                thumbKey is null ? null : await ReadUrlAsync(thumbKey),
                Number(item, "width"),
                Number(item, "height")));
        }

        return result;
    }

    public async Task<bool> DeleteAsync(string ownerId, string photoId)
    {
        var response = await dynamo.DeleteItemAsync(new DeleteItemRequest
        {
            TableName = tableName,
            Key = new Dictionary<string, AttributeValue>
            {
                ["ownerId"] = new(ownerId),
                ["photoId"] = new(photoId),
            },
            ReturnValues = ReturnValue.ALL_OLD,
        });

        if (response.Attributes is not { Count: > 0 } deleted)
            return false;

        await s3.DeleteObjectAsync(bucketName, deleted["originalKey"].S);
        if (Text(deleted, "thumbKey") is { } thumbKey)
            await s3.DeleteObjectAsync(bucketName, thumbKey);

        return true;
    }

    private Task<string> ReadUrlAsync(string key) =>
        s3.GetPreSignedURLAsync(new GetPreSignedUrlRequest
        {
            BucketName = bucketName,
            Key = key,
            Verb = HttpVerb.GET,
            Expires = DateTime.UtcNow.Add(UrlLifetime),
        });

    private static string? Text(Dictionary<string, AttributeValue> item, string name) =>
        item.TryGetValue(name, out var value) ? value.S : null;

    private static int? Number(Dictionary<string, AttributeValue> item, string name) =>
        item.TryGetValue(name, out var value) && int.TryParse(value.N, CultureInfo.InvariantCulture, out var number)
            ? number
            : null;
}
