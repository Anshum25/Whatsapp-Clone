* [`POST /channels/create`](/api/create-channel): Added `is_broadcast`
  parameter, which creates a one-way channel that people follow, rather
  than a group conversation.
* [`GET /streams`](/api/get-streams), [`GET /events`](/api/get-events),
  [`POST /register`](/api/register-queue),
  [`GET /users/me/subscriptions`](/api/get-subscriptions): Added
  `is_broadcast` field to channel objects.
