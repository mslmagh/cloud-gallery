using System.Security.Claims;
using System.Text.RegularExpressions;
using Amazon;
using Amazon.DynamoDBv2;
using Amazon.S3;
using Api;
using Microsoft.AspNetCore.Authentication.JwtBearer;

var builder = WebApplication.CreateBuilder(args);

string Required(string key) =>
    builder.Configuration[key] is { Length: > 0 } value
        ? value
        : throw new InvalidOperationException($"Missing configuration value '{key}'.");

var tenantId = Required("AzureAd:TenantId");
var clientId = Required("AzureAd:ClientId");
var awsRegion = RegionEndpoint.GetBySystemName(Required("Aws:Region"));
var allowedOrigins = Required("AllowedOrigins").Split(';', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

builder.Services
    .AddAuthentication(JwtBearerDefaults.AuthenticationScheme)
    .AddJwtBearer(options =>
    {
        // Signing keys and the issuer are read from the tenant's metadata, so
        // only tokens issued by this Entra ID tenant for this app are accepted.
        options.Authority = $"https://login.microsoftonline.com/{tenantId}/v2.0";
        options.TokenValidationParameters.ValidAudiences = [clientId, $"api://{clientId}"];
        // Keep the short claim names ("oid", "scp") that Entra ID issues.
        options.MapInboundClaims = false;
    });

builder.Services.AddAuthorizationBuilder()
    .AddPolicy("GalleryUser", policy => policy
        .RequireAuthenticatedUser()
        .RequireAssertion(context =>
            (context.User.FindFirstValue("scp") ?? "").Split(' ').Contains("access_as_user")));

builder.Services.AddCors(options => options.AddDefaultPolicy(policy => policy
    .WithOrigins(allowedOrigins)
    .WithMethods("GET", "POST", "DELETE")
    .WithHeaders("authorization", "content-type")));

// Credentials come from the default chain: on App Service the two AWS_*
// settings resolved from Key Vault, locally the developer's own AWS login.
builder.Services.AddSingleton<IAmazonS3>(_ => new AmazonS3Client(awsRegion));
builder.Services.AddSingleton<IAmazonDynamoDB>(_ => new AmazonDynamoDBClient(awsRegion));
builder.Services.AddSingleton<PhotoStore>();

var app = builder.Build();

app.UseCors();
app.UseAuthentication();
app.UseAuthorization();

app.MapGet("/api/health", () => Results.Ok(new { status = "ok" }));

var photos = app.MapGroup("/api/photos").RequireAuthorization("GalleryUser");

photos.MapGet("/", async (ClaimsPrincipal user, PhotoStore store) =>
    Results.Ok(await store.ListAsync(OwnerId(user))));

photos.MapPost("/", async (CreatePhotoRequest request, ClaimsPrincipal user, PhotoStore store) =>
{
    var title = request.Title?.Trim() ?? "";
    if (title.Length is 0 or > 80)
        return Results.BadRequest(new { error = "Title must be 1 to 80 characters." });
    if (!PhotoStore.AllowedContentTypes.Contains(request.ContentType ?? ""))
        return Results.BadRequest(new { error = "Only JPEG, PNG and WebP images are accepted." });

    return Results.Ok(await store.CreateAsync(OwnerId(user), title, request.ContentType!));
});

photos.MapDelete("/{photoId}", async (string photoId, ClaimsPrincipal user, PhotoStore store) =>
{
    if (!PhotoIdPattern().IsMatch(photoId))
        return Results.NotFound();

    return await store.DeleteAsync(OwnerId(user), photoId) ? Results.NoContent() : Results.NotFound();
});

app.Run();

// "oid" is the user's stable object ID in the tenant; every record and file is keyed by it.
static string OwnerId(ClaimsPrincipal user) =>
    user.FindFirstValue("oid") ?? throw new InvalidOperationException("Token has no 'oid' claim.");

partial class Program
{
    [GeneratedRegex("^[0-9]{17}-[0-9a-f]{8}$")]
    private static partial Regex PhotoIdPattern();
}
