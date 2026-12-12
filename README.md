# Cloud Gallery

A small gallery for game screenshots. You sign in with a Microsoft account, upload an image with a title, and it shows up in your own gallery with a thumbnail. I build games in Unity, so a screenshot gallery seemed like a reasonable thing to make for the cloud computing term project.

The app itself is deliberately simple. Most of the work went into running it across two clouds: the website and the API are on Azure, while the files, the database and the thumbnail function are on AWS.

## Architecture

```mermaid
flowchart LR
    user([Browser])

    subgraph azure[Azure]
        web[Static Web Apps<br/>front end]
        api[App Service<br/>.NET API]
        entra[Entra ID]
        vault[Key Vault]
    end

    subgraph aws[AWS, eu-north-1]
        s3[(S3<br/>private bucket)]
        fn[Lambda<br/>thumbnailer]
        db[(DynamoDB)]
    end

    ga[Google Analytics 4]

    user -->|loads the page| web
    user -->|signs in| entra
    user -->|API calls with token| api
    user -->|uploads with presigned URL| s3
    user -.->|events| ga
    api -->|reads AWS keys| vault
    api -->|photo records| db
    api -->|presigned URLs, delete| s3
    s3 -->|object created| fn
    fn -->|writes thumbnail| s3
    fn -->|marks photo ready| db
```

What happens on an upload:

1. The front end asks the API for an upload slot. The API writes a `pending` record to DynamoDB and returns a presigned S3 URL that is valid for 10 minutes.
2. The browser sends the file straight to S3. It never goes through the API.
3. S3 triggers the Lambda function, which creates a 480 px thumbnail and changes the record to `ready` (or `failed`).
4. The page polls the API until the thumbnail appears.

## What runs where, and why

| Part | Service | Cloud |
|---|---|---|
| Front end (plain JavaScript, built with Vite) | Static Web Apps, Free | Azure |
| API (.NET 10 minimal API) | App Service, F1 | Azure |
| Sign-in | Entra ID app registration | Azure |
| Secrets | Key Vault | Azure |
| Images | S3, public access blocked | AWS |
| Database | DynamoDB, on demand | AWS |
| Thumbnail function (Python) | Lambda, triggered by S3 | AWS |
| Analytics | Google Analytics 4 | Google |

Sign-in had to be Entra ID, so keeping the web side and the API on Azure next to it was the natural choice. For the upload-triggers-a-function part, S3 and Lambda are very easy to wire together, and DynamoDB costs practically nothing at this size. I put Azure in Sweden Central and AWS in Stockholm so the calls between them stay short. (West Europe was my first idea, but the student subscription would not create resources there. The Static Web App is managed from East US 2 for a similar reason, although the pages are served from the edge.)

The two clouds talk to each other in two places. At runtime the API calls S3 and DynamoDB with an IAM user that can only touch this bucket and this table. At deploy time the Azure Terraform stack reads the outputs of the AWS stack from its remote state.

## Sign-in and secrets

The API only accepts tokens issued by my Entra ID tenant for this app, with the `access_as_user` scope. Every record and file is keyed by the user's object ID, so people only see their own photos. The app is single tenant, which means an account from outside the tenant cannot sign in.

There are no secrets in the repository. The only real secret is the AWS access key the API uses. Terraform creates it and stores it in Key Vault, and App Service reads it through a Key Vault reference with a managed identity. The key is also present in the Terraform state, which lives in a private, encrypted bucket. GitHub Actions logs in to both clouds with OIDC, so no cloud credentials are stored in GitHub either.

## Analytics

The front end sends three custom events: `upload_photo`, `delete_photo` and `login`. The measurement ID comes from the `GA_MEASUREMENT_ID` repository variable, which I added with `gh variable set`. The bootstrap stack can manage it too through `ga_measurement_id`, but I left that empty. Without the variable, analytics stays off.

## Deploying it

There are three Terraform stacks under `infra/`:

- `bootstrap`: remote state storage, the OIDC identities for GitHub, the resource groups, budget alerts and the repository variables. It is run once from a local machine because the pipeline depends on it.
- `aws`: bucket, table, Lambda and the IAM user for the API.
- `azure`: Static Web App, App Service, Key Vault and the Entra ID app.

You need the Azure, AWS and GitHub CLIs, Terraform 1.10 or newer and Python. Then:

```powershell
az login
aws login
gh auth login
Copy-Item infra/bootstrap/terraform.tfvars.example infra/bootstrap/terraform.tfvars
# fill in terraform.tfvars
./scripts/bootstrap.ps1
```

After that, everything goes through GitHub Actions:

- Opening a pull request builds the code, runs the tests and `terraform fmt`, then posts the `terraform plan` of both clouds as a comment.
- Merging to `main` applies the AWS stack, then the Azure stack, deploys the API and the front end, and finishes with a smoke test.

One thing that cost me a failed deploy: GitHub put numeric IDs into the OIDC subject for this repository, so the usual `repo:owner/name` trust did not match. The bootstrap stack builds the subject in the new format. If your repository still gets the old one, adjust `github_subjects` in `infra/bootstrap/variables.tf`.

### Tearing it down

Run the `Destroy` workflow from the Actions tab and type `destroy` to confirm. It removes the Azure stack first and then the AWS stack, including the uploaded images. The bootstrap stack stays, so the next deploy works without setting anything up again.

### Created by hand

- The Azure subscription, the AWS account and the GitHub repository, which have to exist before Terraform can do anything.
- The Google Analytics property. It is outside both cloud providers and its terms have to be accepted in the browser.
- The `GA_MEASUREMENT_ID` repository variable. It only holds the ID of that property, so I added it directly.
- The first run of the bootstrap stack, from my own machine. It is still Terraform, just not run by the pipeline.

## Cost

Both clouds have a 5 USD monthly budget alert.

| Item | Expected per month |
|---|---|
| Static Web Apps (Free), App Service (F1), Entra ID | 0 |
| Key Vault, state storage account | a few cents |
| S3, DynamoDB, Lambda, CloudWatch logs | a few cents at demo traffic |
| GitHub Actions | 0 (within the free minutes) |

I expect the total to stay under 0.50 USD a month, far below the 30 USD limit of the assignment.

Actual cost on 12 December 2026: the AWS bill for December is 0.00 USD, and Azure cost analysis for `rg-cloudgallery` shows less than 0.01 USD.

![AWS bill for December](docs/cost-aws.png)

![Azure cost analysis for rg-cloudgallery](docs/cost-azure.png)

## Known limitations

- The free App Service plan goes to sleep, so the first request can take 20 seconds or more.
- The API uses a long-lived AWS access key. Letting the managed identity assume an AWS role would remove it.
- If an upload is interrupted, the record stays `pending` until you delete it.
- The 8 MB size limit is checked in the browser and again in the Lambda function, but the presigned URL itself does not enforce it.
- The gallery shows the latest 60 photos, with no paging.

## Demo video

https://youtu.be/cU31fj6QkLY

## Contributions

This is a one-person project. Müslüm Agah (student number 20210808042) did the application, the Terraform code, the pipelines and this documentation.
