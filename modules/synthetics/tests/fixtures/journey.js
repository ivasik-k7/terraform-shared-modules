// A login journey: reads the test user's password from Secrets Manager at run time,
// so nothing secret is in the canary's configuration or in Terraform state.
const synthetics = require('@aws/synthetics-puppeteer');
const { SecretsManagerClient, GetSecretValueCommand } = require('@aws-sdk/client-secrets-manager');

exports.handler = async () => {
  const secret = await new SecretsManagerClient({}).send(new GetSecretValueCommand({ SecretId: process.env.LOGIN_SECRET_ARN }));
  const { username, password } = JSON.parse(secret.SecretString);
  const page = await synthetics.getPage();

  await synthetics.executeStep('open login', async () => {
    await page.goto(process.env.LOGIN_URL, { waitUntil: 'networkidle0', timeout: 30000 });
  });
  await synthetics.executeStep('sign in', async () => {
    await page.type('#username', username);
    await page.type('#password', password);
    await Promise.all([page.waitForNavigation({ timeout: 30000 }), page.click('button[type=submit]')]);
    await page.waitForSelector('[data-testid=account-home]', { visible: true, timeout: 30000 });
  });
};
